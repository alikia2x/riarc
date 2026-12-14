import AppKit
import Combine

struct CommandBarSplitPaneSummary: Equatable, Sendable {
	let title: String
	let faviconKey: String?
}

enum CommandBarLeadingIcon: Equatable {
	case favicon(NSImage)
	case symbol(String)
}

enum CommandBarSuggestionKind: Equatable, Sendable {
	case web
	case search
	case archive
	case switchToTab(spaceName: String?)
	case action(symbol: String)
}

enum CommandBarMatchCategory: Equatable, Sendable {
	case other
	case url
	case history
	case bookmark
	case search

	init(cCategory: ri_omnibar_match_category) {
		switch cCategory {
		case RI_OMNIBAR_CATEGORY_URL:
			self = .url
		case RI_OMNIBAR_CATEGORY_HISTORY:
			self = .history
		case RI_OMNIBAR_CATEGORY_BOOKMARK:
			self = .bookmark
		case RI_OMNIBAR_CATEGORY_SEARCH:
			self = .search
		default:
			self = .other
		}
	}
}

enum CommandBarInlineAutocomplete {
	static func suffix(
		for typedText: String,
		fillIntoEdit: String?,
		sdkInlineAutocompletion: String?
	) -> String? {
		guard !typedText.isEmpty,
		      !typedText.contains(where: \.isNewline),
		      !typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
		      !(typedText.first?.isWhitespace ?? false) else {
			return nil
		}
		if let sdkInlineAutocompletion {
			guard !sdkInlineAutocompletion.isEmpty,
			      !sdkInlineAutocompletion.contains(where: \.isNewline) else {
				return nil
			}
			return sdkInlineAutocompletion
		}
		guard let fillIntoEdit, !fillIntoEdit.isEmpty else {
			return nil
		}
		return suffix(for: typedText, fillIntoEdit: fillIntoEdit)
	}

	static func suffix(for typedText: String, fillIntoEdit: String) -> String? {
		guard !typedText.isEmpty,
		      !typedText.contains(where: \.isNewline),
		      !typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
		      !(typedText.first?.isWhitespace ?? false),
		      !fillIntoEdit.isEmpty else {
			return nil
		}

		let lowerTyped = typedText.lowercased()
		var candidates: [String] = []

		func appendCandidate(_ raw: String) {
			guard !raw.isEmpty else { return }
			// Prefer stripping trailing "/" on root-only host URLs (e.g. "waka.a2x.im/" -> "waka.a2x.im")
			// unless the user explicitly typed a trailing slash.
			if !typedText.hasSuffix("/"), raw.hasSuffix("/") {
				let withoutTrailing = String(raw.dropLast())
				let afterScheme: Substring
				if let range = withoutTrailing.range(of: "://") {
					afterScheme = withoutTrailing[range.upperBound...]
				} else {
					afterScheme = withoutTrailing[...]
				}
				if !afterScheme.contains("/"), !withoutTrailing.isEmpty, !candidates.contains(withoutTrailing) {
					candidates.append(withoutTrailing)
				}
			}
			if !candidates.contains(raw) {
				candidates.append(raw)
			}
		}

		appendCandidate(fillIntoEdit)

		if !typedText.contains("://") {
			let lowerFill = fillIntoEdit.lowercased()
			var schemeless: String?
			if lowerFill.hasPrefix("https://") {
				schemeless = String(fillIntoEdit.dropFirst("https://".count))
			} else if lowerFill.hasPrefix("http://") {
				schemeless = String(fillIntoEdit.dropFirst("http://".count))
			}
			if let schemeless {
				appendCandidate(schemeless)
				if !lowerTyped.hasPrefix("www."), schemeless.lowercased().hasPrefix("www.") {
					appendCandidate(String(schemeless.dropFirst("www.".count)))
				}
			} else if !lowerTyped.hasPrefix("www."), lowerFill.hasPrefix("www.") {
				appendCandidate(String(fillIntoEdit.dropFirst("www.".count)))
			}
		}

		for candidate in candidates {
			guard candidate.count > typedText.count else { continue }
			if candidate.lowercased().hasPrefix(lowerTyped) {
				let startIdx = candidate.index(candidate.startIndex, offsetBy: typedText.count)
				let suffix = String(candidate[startIdx...])
				if !suffix.isEmpty {
					return suffix
				}
			}
		}
		return nil
	}
}

struct CommandBarSuggestion {
	let title: String
	let detail: String
	let isSearch: Bool
	let kind: CommandBarSuggestionKind
	var faviconKey: String? = nil
	var fillIntoEdit: String? = nil
	var inlineAutocompletion: String? = nil
	var matchCategory: CommandBarMatchCategory? = nil
	var splitPanes: [CommandBarSplitPaneSummary]? = nil
	var usesClockFallbackIcon: Bool = false

	init(
		title: String,
		detail: String,
		isSearch: Bool,
		faviconKey: String? = nil,
		fillIntoEdit: String? = nil,
		inlineAutocompletion: String? = nil,
		matchCategory: CommandBarMatchCategory? = nil,
		splitPanes: [CommandBarSplitPaneSummary]? = nil,
		usesClockFallbackIcon: Bool = false
	) {
		self.title = title
		self.detail = detail
		self.isSearch = isSearch
		self.kind = isSearch ? .search : .web
		self.faviconKey = faviconKey
		self.fillIntoEdit = fillIntoEdit
		self.inlineAutocompletion = inlineAutocompletion
		self.matchCategory = matchCategory
		self.splitPanes = splitPanes
		self.usesClockFallbackIcon = usesClockFallbackIcon
	}

	init(
		title: String,
		detail: String,
		kind: CommandBarSuggestionKind,
		faviconKey: String? = nil,
		fillIntoEdit: String? = nil,
		inlineAutocompletion: String? = nil,
		matchCategory: CommandBarMatchCategory? = nil,
		splitPanes: [CommandBarSplitPaneSummary]? = nil,
		usesClockFallbackIcon: Bool = false
	) {
		self.title = title
		self.detail = detail
		self.isSearch = (kind == .search)
		self.kind = kind
		self.faviconKey = faviconKey
		self.fillIntoEdit = fillIntoEdit
		self.inlineAutocompletion = inlineAutocompletion
		self.matchCategory = matchCategory
		self.splitPanes = splitPanes
		self.usesClockFallbackIcon = usesClockFallbackIcon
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
	@Published private(set) var inlineCompletionSuffix = ""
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
	private var isInitialEditLocationText = false
	private(set) var suppressInlineAutocomplete = false

	var effectiveSubmissionText: String {
		inlineCompletionSuffix.isEmpty ? text : (text + inlineCompletionSuffix)
	}

	var resolvedLeadingIcon: CommandBarLeadingIcon {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty && newTab && !snapshot.explicitSelection {
			return .symbol("magnifyingglass")
		}
		if snapshot.suggestions.indices.contains(snapshot.selected) {
			let selectedSuggestion = snapshot.suggestions[snapshot.selected]
			switch selectedSuggestion.kind {
			case .search:
				return .symbol("magnifyingglass")
			case .action(let symbol):
				return .symbol(symbol)
			case .archive:
				if let image = favicon(for: selectedSuggestion.faviconKey) {
					return .favicon(image)
				}
				return .symbol("archivebox")
			case .web:
				if isInitialEditLocationText && snapshot.selected == 0 {
					if let activeFavicon = favicon ?? favicon(for: selectedSuggestion.faviconKey) {
						return .favicon(activeFavicon)
					}
					if trimmed.lowercased().contains("/search?") {
						return .symbol("magnifyingglass")
					}
					return .symbol("globe")
				}
				if let category = selectedSuggestion.matchCategory {
					switch category {
					case .history:
						return .symbol("clock")
					case .search:
						return .symbol("magnifyingglass")
					case .url, .bookmark:
						if let image = favicon(for: selectedSuggestion.faviconKey) {
							return .favicon(image)
						}
						return .symbol("globe")
					case .other:
						if let image = favicon(for: selectedSuggestion.faviconKey) {
							return .favicon(image)
						}
						return .symbol(selectedSuggestion.usesClockFallbackIcon ? "clock" : "globe")
					}
				}
				if let image = favicon(for: selectedSuggestion.faviconKey) {
					return .favicon(image)
				}
				if selectedSuggestion.usesClockFallbackIcon {
					return .symbol("clock")
				}
				return .symbol("globe")
			case .switchToTab:
				if isInitialEditLocationText && snapshot.selected == 0 {
					if let activeFavicon = favicon ?? favicon(for: selectedSuggestion.faviconKey) {
						return .favicon(activeFavicon)
					}
					if trimmed.lowercased().contains("/search?") {
						return .symbol("magnifyingglass")
					}
					return .symbol("globe")
				}
				if let image = favicon(for: selectedSuggestion.faviconKey) {
					return .favicon(image)
				}
				return .symbol("macwindow")
			}
		}
		if !newTab, let favicon {
			return .favicon(favicon)
		}
		return .symbol((newTab || trimmed.isEmpty) ? "magnifyingglass" : "globe")
	}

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
		if !inlineCompletionSuffix.isEmpty {
			inlineCompletionSuffix = ""
		}
		isInitialEditLocationText = (!newTab && !text.isEmpty)
		suppressInlineAutocomplete = false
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
		textChanged(value, isDeleting: false)
	}

	func textChanged(_ value: String, isDeleting: Bool) {
		guard hasMarkedText?() != true else { return }
		let previousText = reportedText
		let previousSuffix = inlineCompletionSuffix
		let deletedInlineSuffixOnly = (isDeleting && value == previousText && !previousSuffix.isEmpty)
		guard value != previousText || deletedInlineSuffixOnly else { return }

		let inferredDeletion = isDeleting
			|| deletedInlineSuffixOnly
			|| (value.count < previousText.count && previousText.lowercased().hasPrefix(value.lowercased()))
		isInitialEditLocationText = false
		suppressInlineAutocomplete = inferredDeletion || value.isEmpty

		if !inferredDeletion && !previousSuffix.isEmpty {
			let previousCombined = previousText + previousSuffix
			if previousCombined.count > value.count,
			   previousCombined.lowercased().hasPrefix(value.lowercased()) {
				let startIdx = previousCombined.index(previousCombined.startIndex, offsetBy: value.count)
				inlineCompletionSuffix = String(previousCombined[startIdx...])
			} else {
				inlineCompletionSuffix = ""
			}
		} else if !inlineCompletionSuffix.isEmpty {
			inlineCompletionSuffix = ""
		}

		reportedText = value
		if text != value {
			text = value
		}
		if snapshot.explicitSelection {
			snapshot.explicitSelection = false
		}
		if !deletedInlineSuffixOnly {
			onChange?(value)
		}
	}

	@discardableResult
	func commitInlineCompletionIfPresent() -> Bool {
		guard !inlineCompletionSuffix.isEmpty else { return false }
		let committed = text + inlineCompletionSuffix
		inlineCompletionSuffix = ""
		isInitialEditLocationText = false
		suppressInlineAutocomplete = true
		reportedText = committed
		text = committed
		onChange?(committed)
		return true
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

		var keys = Set(suggestions.compactMap(\.faviconKey))
		for suggestion in suggestions {
			if let splitPanes = suggestion.splitPanes {
				for pane in splitPanes {
					if let paneKey = pane.faviconKey {
						keys.insert(paneKey)
					}
				}
			}
		}
		if faviconImages.keys.contains(where: { !keys.contains($0) }) {
			faviconImages = faviconImages.filter { keys.contains($0.key) }
		}

		let nextSuffix: String
		if !isInitialEditLocationText,
		   !suppressInlineAutocomplete,
		   !next.explicitSelection,
		   !text.isEmpty,
		   next.suggestions.indices.contains(next.selected) {
			let primary = next.suggestions[next.selected]
			if primary.kind != .search,
			   let computed = CommandBarInlineAutocomplete.suffix(
				for: text,
				fillIntoEdit: primary.fillIntoEdit,
				sdkInlineAutocompletion: primary.inlineAutocompletion
			   ) {
				nextSuffix = computed
			} else {
				nextSuffix = ""
			}
		} else {
			nextSuffix = ""
		}
		if inlineCompletionSuffix != nextSuffix {
			inlineCompletionSuffix = nextSuffix
		}
	}

	func reset() {
		reportedText = ""
		text = ""
		inlineCompletionSuffix = ""
		isInitialEditLocationText = false
		suppressInlineAutocomplete = false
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
		let isReferenced = snapshot.suggestions.contains { suggestion in
			if suggestion.faviconKey == key {
				return true
			}
			return suggestion.splitPanes?.contains(where: { $0.faviconKey == key }) ?? false
		}
		guard isReferenced else { return }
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
		if !inlineCompletionSuffix.isEmpty && index != 0 {
			inlineCompletionSuffix = ""
		}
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
		if !inlineCompletionSuffix.isEmpty && index != 0 {
			inlineCompletionSuffix = ""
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
		if !inlineCompletionSuffix.isEmpty && target != 0 {
			inlineCompletionSuffix = ""
		}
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
