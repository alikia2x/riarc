import AppKit
import Combine

enum CommandBarSubmitDisposition: Equatable, Sendable {
	case defaultAction
	case newTab
	case splitView
}

struct CommandBarSiteSearchEngine: Equatable, Sendable {
	let id: String
	let name: String
	let host: String
	let aliases: [String]
	let urlTemplate: String

	static let builtIn: [CommandBarSiteSearchEngine] = [
		CommandBarSiteSearchEngine(
			id: "youtube",
			name: "YouTube",
			host: "youtube.com",
			aliases: ["yt", "youtube", "youtube.com"],
			urlTemplate: "https://www.youtube.com/results?search_query=%s"
		),
		CommandBarSiteSearchEngine(
			id: "github",
			name: "GitHub",
			host: "github.com",
			aliases: ["gh", "github", "github.com"],
			urlTemplate: "https://github.com/search?q=%s"
		),
		CommandBarSiteSearchEngine(
			id: "wikipedia",
			name: "Wikipedia",
			host: "wikipedia.org",
			aliases: ["wiki", "wikipedia", "wikipedia.org"],
			urlTemplate: "https://en.wikipedia.org/w/index.php?search=%s"
		),
		CommandBarSiteSearchEngine(
			id: "google",
			name: "Google",
			host: "google.com",
			aliases: ["g", "google", "google.com"],
			urlTemplate: "https://www.google.com/search?q=%s"
		),
		CommandBarSiteSearchEngine(
			id: "duckduckgo",
			name: "DuckDuckGo",
			host: "duckduckgo.com",
			aliases: ["ddg", "duckduckgo", "duckduckgo.com"],
			urlTemplate: "https://duckduckgo.com/?q=%s"
		),
		CommandBarSiteSearchEngine(
			id: "reddit",
			name: "Reddit",
			host: "reddit.com",
			aliases: ["r", "reddit", "reddit.com"],
			urlTemplate: "https://www.reddit.com/search/?q=%s"
		),
		CommandBarSiteSearchEngine(
			id: "mdn",
			name: "MDN",
			host: "developer.mozilla.org",
			aliases: ["mdn", "developer.mozilla.org"],
			urlTemplate: "https://developer.mozilla.org/en-US/search?q=%s"
		),
		CommandBarSiteSearchEngine(
			id: "stackoverflow",
			name: "Stack Overflow",
			host: "stackoverflow.com",
			aliases: ["so", "stackoverflow", "stackoverflow.com"],
			urlTemplate: "https://stackoverflow.com/search?q=%s"
		),
		CommandBarSiteSearchEngine(
			id: "amazon",
			name: "Amazon",
			host: "amazon.com",
			aliases: ["az", "amazon", "amazon.com"],
			urlTemplate: "https://www.amazon.com/s?k=%s"
		),
		CommandBarSiteSearchEngine(
			id: "x",
			name: "X",
			host: "x.com",
			aliases: ["x", "twitter", "x.com", "twitter.com"],
			urlTemplate: "https://x.com/search?q=%s"
		)
	]

	static func match(for query: String, suggestedURL: String? = nil) -> CommandBarSiteSearchEngine? {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }

		if let exact = builtIn.first(where: { $0.aliases.contains(trimmed) }) {
			return exact
		}
		if let suggestedURL,
		   let host = URL(string: suggestedURL)?.host?.lowercased() {
			let bareHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
			if let hostMatch = builtIn.first(where: { bareHost == $0.host || bareHost.hasSuffix(".\($0.host)") }) {
				return hostMatch
			}
		}
		if trimmed.count >= 2 {
			return builtIn.first { engine in
				engine.name.lowercased().hasPrefix(trimmed) || engine.host.hasPrefix(trimmed)
			}
		}
		return nil
	}

	func searchURL(for query: String) -> String? {
		BrowserPreferences.buildSearchURL(template: urlTemplate, query: query)
	}
}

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
	case extensionOmnibox(extensionName: String)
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

	static func caseInsensitiveSuffix(of fullString: String, afterPrefix prefix: String) -> String? {
		guard !prefix.isEmpty,
		      let matchRange = fullString.range(
		      	of: prefix,
		      	options: [.caseInsensitive, .anchored]
		      ),
		      matchRange.upperBound < fullString.endIndex else {
			return nil
		}
		let suffix = String(fullString[matchRange.upperBound...])
		return suffix.isEmpty ? nil : suffix
	}

	static func suffix(for typedText: String, fillIntoEdit: String) -> String? {
		guard !typedText.isEmpty,
		      !typedText.contains(where: \.isNewline),
		      !typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
		      !(typedText.first?.isWhitespace ?? false),
		      !fillIntoEdit.isEmpty else {
			return nil
		}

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

		let typedHasWWW = typedText.range(of: "www.", options: [.caseInsensitive, .anchored]) != nil
		if !typedText.contains("://") {
			let schemeless: String?
			if let range = fillIntoEdit.range(of: "https://", options: [.caseInsensitive, .anchored]) {
				schemeless = String(fillIntoEdit[range.upperBound...])
			} else if let range = fillIntoEdit.range(of: "http://", options: [.caseInsensitive, .anchored]) {
				schemeless = String(fillIntoEdit[range.upperBound...])
			} else {
				schemeless = nil
			}
			if let schemeless {
				appendCandidate(schemeless)
				if !typedHasWWW,
				   let wwwRange = schemeless.range(of: "www.", options: [.caseInsensitive, .anchored]) {
					appendCandidate(String(schemeless[wwwRange.upperBound...]))
				}
			} else if !typedHasWWW,
			          let wwwRange = fillIntoEdit.range(of: "www.", options: [.caseInsensitive, .anchored]) {
				appendCandidate(String(fillIntoEdit[wwwRange.upperBound...]))
			}
		}

		for candidate in candidates {
			if let suffix = caseInsensitiveSuffix(of: candidate, afterPrefix: typedText) {
				return suffix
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
	@Published private(set) var activeSiteSearch: CommandBarSiteSearchEngine? = nil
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
	var onSubmitWithDisposition: ((CommandBarSubmitDisposition) -> Void)?
	var onDismiss: (() -> Void)?
	var onFocus: (() -> Void)?
	var onFieldReady: ((NSTextField) -> Void)?
	var hasMarkedText: (() -> Bool)?
	var currentMouseLocation: () -> NSPoint = { NSEvent.mouseLocation }
	private var reportedText = ""
	private var isKeyboardNavigating = false
	private var keyboardAnchorMouseLocation = NSPoint.zero
	private var isInitialEditLocationText = false
	private var suggestionsStaleForCurrentText = false
	private(set) var suppressInlineAutocomplete = false
	private(set) var didRejectInlineCompletion = false

	var effectiveSubmissionText: String {
		if activeSiteSearch != nil {
			return text
		}
		return inlineCompletionSuffix.isEmpty ? text : (text + inlineCompletionSuffix)
	}

	var effectivePlaceholder: String {
		if let engine = activeSiteSearch {
			return "Search \(engine.name)"
		}
		return "Search or Enter URL"
	}

	var candidateSiteSearchEngine: CommandBarSiteSearchEngine? {
		guard activeSiteSearch == nil, !isInitialEditLocationText else { return nil }
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
		var suggestedURL: String? = nil
		if !snapshot.pending,
		   !suggestionsStaleForCurrentText,
		   snapshot.suggestions.indices.contains(snapshot.selected) {
			let selectedSuggestion = snapshot.suggestions[snapshot.selected]
			if let fill = selectedSuggestion.fillIntoEdit, !fill.isEmpty {
				suggestedURL = fill.contains("://") ? fill : "https://\(fill)"
			} else if !selectedSuggestion.detail.isEmpty, selectedSuggestion.detail.contains(".") {
				suggestedURL = "https://\(selectedSuggestion.detail)"
			}
		}
		if suggestedURL == nil, !inlineCompletionSuffix.isEmpty {
			let combined = text + inlineCompletionSuffix
			suggestedURL = combined.contains("://") ? combined : "https://\(combined)"
		}
		return CommandBarSiteSearchEngine.match(for: trimmed, suggestedURL: suggestedURL)
	}

	var resolvedLeadingIcon: CommandBarLeadingIcon {
		if activeSiteSearch != nil {
			return .symbol("magnifyingglass")
		}
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty && !snapshot.explicitSelection {
			return .symbol("magnifyingglass")
		}
		if !snapshot.pending,
		   !suggestionsStaleForCurrentText,
		   snapshot.suggestions.indices.contains(snapshot.selected) {
			let selectedSuggestion = snapshot.suggestions[snapshot.selected]
			switch selectedSuggestion.kind {
			case .search:
				return .symbol("magnifyingglass")
			case .extensionOmnibox:
				if let image = favicon(for: selectedSuggestion.faviconKey) {
					return .favicon(image)
				}
				return .symbol("puzzlepiece.extension")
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
						if let image = favicon(for: selectedSuggestion.faviconKey) {
							return .favicon(image)
						}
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
		if !newTab, isInitialEditLocationText, let favicon {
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
		let clampedIntensity = min(1.0, max(0.0, activeTheme.intensityFactor))
		guard activeTheme.style != .default,
		      clampedIntensity > 0.01,
		      BrowserAppearance.representativeThemeRGB(for: activeTheme) != nil else {
			return NSColor(white: colors.isDark ? 0.22 : 0.26, alpha: 1.0)
		}
		let base = selectionFillColor.usingColorSpace(.sRGB) ?? selectionFillColor
		let r = Double(base.redComponent)
		let g = Double(base.greenComponent)
		let b = Double(base.blueComponent)
		let lum = BrowserAppearance.relativeLuminance(r: r, g: g, b: b)
		if lum <= 0.25 {
			return NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1.0)
		}
		let hsl = BrowserAppearance.rgbToHSL(r: r, g: g, b: b)
		return BrowserAppearance.hslToNSColor(
			hue: hsl.hue,
			saturation: min(0.65, max(hsl.saturation, 0.28)),
			lightness: 0.34,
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
		if activeSiteSearch != nil {
			activeSiteSearch = nil
		}
		isInitialEditLocationText = (!newTab && !text.isEmpty)
		suggestionsStaleForCurrentText = false
		suppressInlineAutocomplete = false
		didRejectInlineCompletion = false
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
			|| (value.count < previousText.count
				&& previousText.range(of: value, options: [.caseInsensitive, .anchored]) != nil)
		isInitialEditLocationText = false
		if self.favicon != nil {
			self.favicon = nil
		}
		suppressInlineAutocomplete = inferredDeletion || value.isEmpty
		didRejectInlineCompletion = deletedInlineSuffixOnly || (inferredDeletion && !value.isEmpty)

		if !inferredDeletion && !previousSuffix.isEmpty {
			let previousCombined = previousText + previousSuffix
			inlineCompletionSuffix = CommandBarInlineAutocomplete.caseInsensitiveSuffix(
				of: previousCombined,
				afterPrefix: value
			) ?? ""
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
			suggestionsStaleForCurrentText = true
			onChange?(value)
		}
	}

	@discardableResult
	func commitInlineCompletionIfPresent() -> Bool {
		guard !inlineCompletionSuffix.isEmpty else { return false }
		let committed = text + inlineCompletionSuffix
		inlineCompletionSuffix = ""
		isInitialEditLocationText = false
		if self.favicon != nil {
			self.favicon = nil
		}
		suppressInlineAutocomplete = true
		didRejectInlineCompletion = false
		reportedText = committed
		text = committed
		suggestionsStaleForCurrentText = true
		onChange?(committed)
		return true
	}

	@discardableResult
	func activateSiteSearchIfAvailable() -> Bool {
		guard let engine = candidateSiteSearchEngine else { return false }
		activeSiteSearch = engine
		inlineCompletionSuffix = ""
		isInitialEditLocationText = false
		if self.favicon != nil {
			self.favicon = nil
		}
		suppressInlineAutocomplete = true
		didRejectInlineCompletion = false
		reportedText = ""
		text = ""
		snapshot = CommandBarSnapshot()
		suggestionsStaleForCurrentText = false
		return true
	}

	func clearSiteSearch() {
		guard let engine = activeSiteSearch else { return }
		activeSiteSearch = nil
		suppressInlineAutocomplete = true
		let restored = engine.host
		reportedText = restored
		text = restored
		suggestionsStaleForCurrentText = true
		onChange?(restored)
	}

	func clearInlineCompletion(suppressUntilNextEdit: Bool = true) {
		guard !inlineCompletionSuffix.isEmpty else { return }
		inlineCompletionSuffix = ""
		if suppressUntilNextEdit {
			suppressInlineAutocomplete = true
			didRejectInlineCompletion = true
		}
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
		suggestionsStaleForCurrentText = false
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
		if activeSiteSearch == nil,
		   !isInitialEditLocationText,
		   !suppressInlineAutocomplete,
		   !next.explicitSelection,
		   !text.isEmpty,
		   next.suggestions.indices.contains(next.selected) {
			let primary = next.suggestions[next.selected]
			let suppressesInline: Bool
			switch primary.kind {
			case .search, .extensionOmnibox:
				suppressesInline = true
			default:
				suppressesInline = false
			}
			if !suppressesInline,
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
		if activeSiteSearch != nil {
			activeSiteSearch = nil
		}
		isInitialEditLocationText = false
		suggestionsStaleForCurrentText = false
		if self.favicon != nil {
			self.favicon = nil
		}
		suppressInlineAutocomplete = false
		didRejectInlineCompletion = false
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
		didRejectInlineCompletion = false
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
		didRejectInlineCompletion = false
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
		didRejectInlineCompletion = false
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

	func submit(disposition: CommandBarSubmitDisposition = .defaultAction) {
		guard hasMarkedText?() != true else { return }
		if let onSubmitWithDisposition {
			onSubmitWithDisposition(disposition)
		} else {
			onSubmit?()
		}
	}
}
