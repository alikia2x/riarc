import AppKit
import Combine
import SwiftUI

struct FocusSpaceSuggestionPayload: Equatable {
	let spaceName: String
	let iconName: String
	let swatchHex: String?
}

typealias InlineURLBarSelectionStyle = ArcCommandBarSelectionStyle

final class InlineURLBarHoverState: ObservableObject {
	@Published var hoveredIndex: Int?
}

final class SidebarInlineURLBarView: NSView {
	weak var delegate: CommandBarDelegate?
	var onPresentationChanged: ((Bool) -> Void)?
	var onOutsideMouseDown: ((NSPoint) -> Void)?
	static let panelRadius: CGFloat = ArcCommandBarStyle.panelRadius
	static let minimumPanelWidth: CGFloat = 350
	static let trailingWindowMargin: CGFloat = 80
	static let bottomWindowMargin: CGFloat = 24
	static let maxVisibleRows = 5
	static let compactEmptyWidth: CGFloat = 350
	static let preferredWidth: CGFloat = ArcCommandBarStyle.maxWidth
	static let inputRowHeight: CGFloat = ArcCommandBarStyle.inlineInputHeight
	static let collapsedInputRowHeight: CGFloat = ArcCommandBarStyle.inlineCollapsedInputHeight
	static let inputTopPadding: CGFloat = 0
	static let suggestionRowHeight: CGFloat = ArcCommandBarStyle.suggestionRowInnerHeight
	static let suggestionRowOuterHeight: CGFloat = ArcCommandBarStyle.suggestionRowOuterHeight
	static let listHorizontalPadding: CGFloat = ArcCommandBarStyle.suggestionListHorizontalPadding
	static let listTopPadding: CGFloat = 0
	static let listBottomPadding: CGFloat = 8
	static let rowHorizontalPadding: CGFloat = ArcCommandBarStyle.suggestionRowHorizontalPadding
	static let rowCornerRadius: CGFloat = ArcCommandBarStyle.suggestionPillCornerRadius
	static let faviconBadgeSize: CGFloat = ArcCommandBarStyle.suggestionFaviconSize
	static let faviconBadgeCornerRadius: CGFloat = ArcCommandBarStyle.suggestionFaviconCornerRadius
	static let faviconImageSize: CGFloat = 18
	static let inputLeadingPadding: CGFloat = 26
	static let inputTrailingPadding: CGFloat = 16
	static let inputIconSize: CGFloat = ArcCommandBarStyle.inputLeadingIconSize
	static let inputIconSpacing: CGFloat = ArcCommandBarStyle.inputIconToTextSpacing
	static let inputFontSize: CGFloat = 14
	static let suggestionFontSize: CGFloat = 14
	static let focusSpaceKeyPrefix = "focus-space:"

	let model: CommandBarViewModel
	let hoverState = InlineURLBarHoverState()
	private let content: NSHostingView<SidebarInlineURLBarContent>
	let glassSurface = ArcPopoverGlassSurfaceView(cornerRadius: SidebarInlineURLBarView.panelRadius)
	var glass: NSVisualEffectView { glassSurface.glassView }
	var panelContent: NSView { glassSurface }
	private weak var inputField: NSTextField?
	private var isPreparingShow = false
	private var anchorRect: NSRect?
	private var anchorTopInsetFromTop: CGFloat?
	private(set) var panelFrame = NSRect.zero
	private var inlineWidthCancellable: AnyCancellable?

	var selectedSuggestion: Int { model.snapshot.selected }
	var hasExplicitSelection: Bool { model.snapshot.explicitSelection }
	var queryText: String { model.text }
	var hoveredSuggestionIndex: Int? { hoverState.hoveredIndex }

	func setHoveredSuggestionIndex(_ index: Int?) {
		if let index, model.snapshot.suggestions.indices.contains(index) {
			if hoverState.hoveredIndex != index {
				hoverState.hoveredIndex = index
			}
		} else if hoverState.hoveredIndex != nil {
			hoverState.hoveredIndex = nil
		}
	}

	static func encodeFocusSpacePayload(_ space: SpaceRecord) -> String {
		let safeIcon = space.iconName.replacingOccurrences(of: "|", with: "")
		let hex: String
		if space.theme.style != .default, let first = space.theme.colors.first {
			let r = Int(round(min(1, max(0, first.red)) * 255))
			let g = Int(round(min(1, max(0, first.green)) * 255))
			let b = Int(round(min(1, max(0, first.blue)) * 255))
			hex = String(format: "#%02X%02X%02X", r, g, b)
		} else {
			hex = ""
		}
		return "\(focusSpaceKeyPrefix)\(safeIcon)|\(hex)|\(space.name)"
	}

	static func decodeFocusSpacePayload(from faviconKey: String?) -> FocusSpaceSuggestionPayload? {
		guard let faviconKey, faviconKey.hasPrefix(focusSpaceKeyPrefix) else { return nil }
		let body = String(faviconKey.dropFirst(focusSpaceKeyPrefix.count))
		let parts = body.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
		guard parts.count == 3 else { return nil }
		let iconName = String(parts[0])
		let hex = parts[1].isEmpty ? nil : String(parts[1])
		let spaceName = String(parts[2])
		guard !spaceName.isEmpty else { return nil }
		return FocusSpaceSuggestionPayload(spaceName: spaceName, iconName: iconName, swatchHex: hex)
	}

	static func selectionStyle(for theme: SpaceTheme, isDark: Bool) -> InlineURLBarSelectionStyle {
		ArcCommandBarStyle.selectionStyle(for: theme, isDark: isDark)
	}

	override init(frame: NSRect) {
		let model = CommandBarViewModel()
		self.model = model
		content = NSHostingView(rootView: SidebarInlineURLBarContent(model: model, hoverState: hoverState))
		super.init(frame: frame)
		wantsLayer = true
		if #available(macOS 14.0, *) {
			clipsToBounds = false
		}
		layer?.masksToBounds = false
		layer?.backgroundColor = NSColor.clear.cgColor
		isHidden = true

		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		glassSurface.attachContentView(content)
		addSubview(glassSurface)
		model.onChange = { [weak self] value in self?.textChanged(value) }
		model.onSubmit = { [weak self] in
			guard let self else { return }
			delegate?.commandBarSubmit(self.model.effectiveSubmissionText, newTab: self.model.newTab, disposition: .defaultAction)
		}
		model.onSubmitWithDisposition = { [weak self] disposition in
			guard let self else { return }
			delegate?.commandBarSubmit(self.model.effectiveSubmissionText, newTab: self.model.newTab, disposition: disposition)
		}
		model.onDismiss = { [weak self] in self?.dismiss() }
		model.onFieldReady = { [weak self] field in self?.inputField = field }
		model.hasMarkedText = { [weak self] in (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false }
		inlineWidthCancellable = Publishers.CombineLatest(model.$text, model.$inlineCompletionSuffix)
			.dropFirst()
			.sink { [weak self] _, _ in
				guard let self, !self.isHidden, !self.isPreparingShow else { return }
				self.needsLayout = true
				self.layoutSubtreeIfNeeded()
			}
		updateAppearance()
	}

	override var isHidden: Bool {
		didSet {
			if isHidden {
				model.isPresented = false
				hoverState.hoveredIndex = nil
			}
			if oldValue != isHidden {
				onPresentationChanged?(!isHidden)
			}
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func updateSuggestions(
		_ values: [CommandBarSuggestion],
		selectedIndex: Int = 0,
		preserveExplicitSelection: Bool = true
	) {
		model.update(values, selected: selectedIndex, preserveExplicitSelection: preserveExplicitSelection)
		if let hovered = hoverState.hoveredIndex, !values.indices.contains(hovered) {
			hoverState.hoveredIndex = nil
		}
		syncListHeight()
		if !isPreparingShow {
			needsLayout = true
			layoutSubtreeIfNeeded()
		}
	}

	func markSuggestionsPending() { model.markPending() }

	func setFavicon(_ image: NSImage?, for key: String) { model.setFavicon(image, for: key) }

	private func textChanged(_ value: String) {
		let text = value as NSString
		let editor = window?.firstResponder as? NSTextView
		let cursor = min(editor?.selectedRange().location ?? text.length, text.length)
		needsLayout = true
		layoutSubtreeIfNeeded()
		delegate?.commandBarChanged(value, cursorUTF8: text.substring(to: cursor).utf8.count)
	}

	func applyTheme(_ theme: SpaceTheme) {
		if model.activeTheme != theme {
			model.activeTheme = theme
		}
		updateAppearance()
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		updateAppearance()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let isDark = ArcPopoverGlassSurfaceView.systemAppearanceIsDark(for: self)
		let colors = BrowserColors(isDark: isDark)
		if model.colors.isDark != colors.isDark {
			model.colors = colors
		}
		glassSurface.applySystemAppearance(isDark: isDark)
	}

	static func resolvedPanelWidth(
		forQueryText queryText: String,
		inlineCompletionSuffix: String = "",
		anchorRect: NSRect?,
		containerWidth: CGFloat
	) -> CGFloat {
		let anchorX = max(8, anchorRect?.minX ?? 8)
		let minWidth = max(minimumPanelWidth, anchorRect?.width ?? 0)
		guard containerWidth > 0 else {
			return min(preferredWidth, minWidth).rounded()
		}
		let availableWithTrailingMargin = containerWidth - anchorX - trailingWindowMargin
		let safeUpperBound = max(0, containerWidth - anchorX - 8)
		let maxWidth = min(preferredWidth, min(safeUpperBound, max(240, availableWithTrailingMargin)))

		let displayed: String
		if queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			displayed = "Search or Enter URL..."
		} else {
			displayed = queryText + inlineCompletionSuffix
		}
		let font = NSFont.systemFont(ofSize: inputFontSize, weight: .medium)
		let measuredTextWidth = ceil((displayed as NSString).size(withAttributes: [.font: font]).width)
		let chromeHorizontalOverhead = inputLeadingPadding + inputIconSize + inputIconSpacing + inputTrailingPadding + 14
		let desiredWidth = max(minWidth, ceil(measuredTextWidth + chromeHorizontalOverhead))
		return min(desiredWidth, maxWidth).rounded()
	}

	func updateAnchorRect(_ nextAnchorRect: NSRect) {
		guard nextAnchorRect.width > 0, nextAnchorRect.height > 0 else { return }
		let nextTopInset: CGFloat? = bounds.height > 0
			? max(12, bounds.height - nextAnchorRect.maxY)
			: anchorTopInsetFromTop
		let rectChanged = anchorRect != nextAnchorRect
		let topInsetChanged = anchorTopInsetFromTop != nextTopInset
		guard rectChanged || topInsetChanged else { return }
		anchorRect = nextAnchorRect
		if let nextTopInset {
			anchorTopInsetFromTop = nextTopInset
		}
		if !isHidden && !isPreparingShow {
			syncListHeight()
			needsLayout = true
			layoutSubtreeIfNeeded()
		}
	}

	private func resolvedAnchorTopY(for size: NSSize) -> CGFloat {
		if let topInset = anchorTopInsetFromTop {
			return min(size.height - 12, max(Self.collapsedInputRowHeight + 12, size.height - topInset))
		}
		if let anchorRect {
			return min(size.height - 12, anchorRect.maxY)
		}
		return min(size.height - 12, max(48, size.height - SidebarHeaderView.urlBarTopOffset))
	}

	private func computedListHeight(for size: NSSize) -> CGFloat {
		let anchorTopY = resolvedAnchorTopY(for: size)
		let availableListHeight = max(
			0,
			anchorTopY
				- Self.inputTopPadding
				- Self.inputRowHeight
				- Self.listTopPadding
				- Self.listBottomPadding
				- Self.bottomWindowMargin
		)
		let fittingRows = Int(floor(availableListHeight / Self.suggestionRowOuterHeight))
		let visibleRows = min(model.snapshot.suggestions.count, min(Self.maxVisibleRows, max(0, fittingRows)))
		return CGFloat(visibleRows) * Self.suggestionRowOuterHeight
	}

	private func syncListHeight() {
		let listHeight = computedListHeight(for: bounds.size)
		if model.listHeight != listHeight {
			model.listHeight = listHeight
		}
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		syncListHeight()
	}

	override func layout() {
		super.layout()
		let anchorX = max(8, anchorRect?.minX ?? 8).rounded()
		let anchorTopY = resolvedAnchorTopY(for: bounds.size)
		let width = Self.resolvedPanelWidth(
			forQueryText: model.text,
			inlineCompletionSuffix: model.inlineCompletionSuffix,
			anchorRect: anchorRect,
			containerWidth: bounds.width
		)
		let listHeight = computedListHeight(for: bounds.size)
		if model.listHeight != listHeight {
			model.listHeight = listHeight
		}
		let showsList = !model.snapshot.suggestions.isEmpty && listHeight > 0
		let height = showsList
			? (Self.inputTopPadding + Self.inputRowHeight + Self.listTopPadding + listHeight + Self.listBottomPadding)
			: Self.collapsedInputRowHeight
		let panelY = max(12, anchorTopY - height)
		let nextFrame = NSRect(x: anchorX, y: panelY, width: width, height: height)
		panelFrame = nextFrame

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		if glassSurface.frame != nextFrame {
			glassSurface.frame = nextFrame
		}
		glassSurface.layoutSubtreeIfNeeded()
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden else { return nil }
		if !panelFrame.contains(convert(point, from: superview)) { return self }
		return super.hitTest(point)
	}

	override func mouseDown(with event: NSEvent) {
		if !panelFrame.contains(convert(event.locationInWindow, from: nil)) {
			onOutsideMouseDown?(event.locationInWindow)
			dismiss()
		}
	}

	func show(
		value: String,
		favicon: NSImage? = nil,
		theme: SpaceTheme = .default,
		anchorRect: NSRect? = nil,
		newTab: Bool = false
	) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		isPreparingShow = true
		self.anchorRect = anchorRect
		if let anchorRect, bounds.height > 0 {
			self.anchorTopInsetFromTop = max(12, bounds.height - anchorRect.maxY)
		} else {
			self.anchorTopInsetFromTop = nil
		}
		hoverState.hoveredIndex = nil
		isHidden = false
		model.show(newTab: newTab, text: value, favicon: favicon, theme: theme)
		updateAppearance()
		delegate?.commandBarChanged(value, cursorUTF8: value.utf8.count)
		isPreparingShow = false
		syncListHeight()
		needsLayout = true
		layoutSubtreeIfNeeded()
		CATransaction.commit()
		focusInput(initialValue: value)
	}

	private func focusInput(initialValue: String) {
		let expectedPresentationID = model.presentationID
		let shouldSelectAll = !initialValue.isEmpty
		let inputTextColor = ArcCommandBarStyle.primaryText(isDark: model.colors.isDark)
		let style = Self.selectionStyle(for: model.activeTheme, isDark: model.colors.isDark)
		if let field = inputField {
			if field.stringValue != initialValue {
				field.stringValue = initialValue
			}
			_ = CommandBarInputField.focus(
				field,
				textColor: inputTextColor,
				selectionFillColor: style.inputSelectionFill,
				selectionTextColor: style.inputSelectionText,
				selectAll: shouldSelectAll
			)
		}
		DispatchQueue.main.async { [weak self] in
			guard let self,
			      !self.isHidden,
			      self.model.isPresented,
			      self.model.presentationID == expectedPresentationID,
			      let field = self.inputField else { return }
			let allowSelectAll = shouldSelectAll && field.stringValue == initialValue
			let resolvedTextColor = ArcCommandBarStyle.primaryText(isDark: self.model.colors.isDark)
			let resolvedStyle = Self.selectionStyle(for: self.model.activeTheme, isDark: self.model.colors.isDark)
			_ = CommandBarInputField.focus(
				field,
				textColor: resolvedTextColor,
				selectionFillColor: resolvedStyle.inputSelectionFill,
				selectionTextColor: resolvedStyle.inputSelectionText,
				selectAll: allowSelectAll,
				onlySelectIfFocusing: true
			)
		}
	}

	func dismiss() {
		guard !isHidden else { return }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		hoverState.hoveredIndex = nil
		isHidden = true
		CATransaction.commit()
		delegate?.commandBarDismiss()
	}

	func hideSilently() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		hoverState.hoveredIndex = nil
		isHidden = true
		model.reset()
		CATransaction.commit()
	}

	static func disambiguatedDetail(at index: Int, in suggestions: [CommandBarSuggestion]) -> String? {
		guard suggestions.indices.contains(index) else { return nil }
		let candidate = suggestions[index]
		switch candidate.kind {
		case .search:
			return nil
		case .extensionOmnibox(let extensionName):
			if !candidate.detail.isEmpty {
				return candidate.detail
			}
			return extensionName.isEmpty ? nil : extensionName
		case .archive:
			return candidate.detail.isEmpty ? nil : candidate.detail
		case .web, .switchToTab:
			let normalizedTitle = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			guard !normalizedTitle.isEmpty, !candidate.detail.isEmpty else { return nil }
			let hasDuplicateTitleWithDifferentDetail = suggestions.enumerated().contains { otherIndex, other in
				otherIndex != index
					&& other.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedTitle
					&& other.detail != candidate.detail
			}
			return hasDuplicateTitleWithDifferentDetail ? candidate.detail : nil
		case .action:
			return nil
		}
	}
}

private struct SidebarInlineURLBarContent: View {
	@ObservedObject var model: CommandBarViewModel
	@ObservedObject var hoverState: InlineURLBarHoverState

	private var colors: BrowserColors { model.colors }
	private var primaryTextColor: NSColor { ArcCommandBarStyle.primaryText(isDark: colors.isDark) }
	private var secondaryTextColor: NSColor { ArcCommandBarStyle.secondaryText(isDark: colors.isDark) }

	private var selectionStyle: InlineURLBarSelectionStyle {
		SidebarInlineURLBarView.selectionStyle(for: model.activeTheme, isDark: colors.isDark)
	}

	private var effectiveInputRowHeight: CGFloat {
		(model.snapshot.suggestions.isEmpty || model.listHeight <= 0)
			? SidebarInlineURLBarView.collapsedInputRowHeight
			: SidebarInlineURLBarView.inputRowHeight
	}

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: SidebarInlineURLBarView.inputIconSpacing) {
				Group {
					switch model.resolvedLeadingIcon {
					case .favicon(let favicon):
						Image(nsImage: favicon)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: SidebarInlineURLBarView.inputIconSize, height: SidebarInlineURLBarView.inputIconSize)
							.clipShape(RoundedRectangle(cornerRadius: SidebarInlineURLBarView.faviconBadgeCornerRadius, style: .continuous))
					case .symbol(let symbolName):
						Image(systemName: symbolName)
							.font(.system(size: 13.5, weight: .regular))
							.foregroundColor(Color(nsColor: secondaryTextColor))
					}
				}
				.frame(width: SidebarInlineURLBarView.inputIconSize, height: SidebarInlineURLBarView.inputIconSize)
				.accessibilityHidden(true)

				CommandBarInputField(
					text: $model.text,
					inlineCompletionSuffix: model.inlineCompletionSuffix,
					placeholder: "Search or Enter URL...",
					placeholderColor: secondaryTextColor,
					font: .systemFont(ofSize: SidebarInlineURLBarView.inputFontSize, weight: .medium),
					textColor: primaryTextColor,
					selectionFillColor: selectionStyle.inputSelectionFill,
					selectionTextColor: selectionStyle.inputSelectionText,
					presentationID: model.presentationID,
					isPresented: model.isPresented,
					onTextChanged: { value in model.textChanged(value) },
					onTextChangedWithDeletion: { value, isDeleting in model.textChanged(value, isDeleting: isDeleting) },
					onCommitInlineCompletion: { model.commitInlineCompletionIfPresent() },
					onClearInlineCompletion: { model.clearInlineCompletion() },
					onMoveSelection: { delta in model.moveSelection(by: delta) },
					onSubmit: { model.submit() },
					onSubmitWithDisposition: { disposition in model.submit(disposition: disposition) },
					onCancel: { model.onDismiss?() },
					onFieldReady: { field in model.onFieldReady?(field) }
				)
				.frame(minHeight: 19, maxHeight: 22)
			}
			.padding(.leading, SidebarInlineURLBarView.inputLeadingPadding)
			.padding(.trailing, SidebarInlineURLBarView.inputTrailingPadding)
			.frame(height: effectiveInputRowHeight)
			.padding(.top, SidebarInlineURLBarView.inputTopPadding)

			if !model.snapshot.suggestions.isEmpty && model.listHeight > 0 {
				ScrollViewReader { proxy in
					ScrollView(.vertical, showsIndicators: false) {
						VStack(spacing: 0) {
							ForEach(Array(model.snapshot.suggestions.enumerated()), id: \.offset) { index, suggestion in
								InlineURLBarSuggestionRow(
									model: model,
									hoverState: hoverState,
									selectionStyle: selectionStyle,
									suggestion: suggestion,
									index: index,
									detailOverride: SidebarInlineURLBarView.disambiguatedDetail(
										at: index,
										in: model.snapshot.suggestions
									)
								)
								.id(index)
							}
						}
					}
					.onValueChange(of: model.snapshot.selected) { index in proxy.scrollTo(index) }
					.onValueChange(of: model.snapshot.revision) { _ in proxy.scrollTo(model.snapshot.selected) }
				}
				.frame(height: model.listHeight)
				.padding(.horizontal, SidebarInlineURLBarView.listHorizontalPadding)
				.padding(.top, SidebarInlineURLBarView.listTopPadding)
				.padding(.bottom, SidebarInlineURLBarView.listBottomPadding)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.transaction { $0.animation = nil }
	}
}

private struct InlineURLBarSuggestionRow: View {
	@ObservedObject var model: CommandBarViewModel
	@ObservedObject var hoverState: InlineURLBarHoverState
	let selectionStyle: InlineURLBarSelectionStyle
	let suggestion: CommandBarSuggestion
	let index: Int
	let detailOverride: String?

	private var colors: BrowserColors { model.colors }
	private var primaryTextColor: NSColor { ArcCommandBarStyle.primaryText(isDark: colors.isDark) }
	private var secondaryTextColor: NSColor { ArcCommandBarStyle.secondaryText(isDark: colors.isDark) }
	private var selected: Bool { index == model.snapshot.selected }
	private var isHovered: Bool { hoverState.hoveredIndex == index }

	private var focusSpacePayload: FocusSpaceSuggestionPayload? {
		guard case .action = suggestion.kind else { return nil }
		return SidebarInlineURLBarView.decodeFocusSpacePayload(from: suggestion.faviconKey)
	}

	private var rowBackgroundFill: Color {
		if selected {
			return Color(nsColor: selectionStyle.rowFill)
		}
		if isHovered {
			return Color(nsColor: selectionStyle.hoverFill)
		}
		return .clear
	}

	private var resolvedDetail: String {
		detailOverride ?? ""
	}

	private var trailingBadgeText: String? {
		switch suggestion.kind {
		case .archive:
			return "Archived"
		case .extensionOmnibox(let extensionName):
			return extensionName.isEmpty ? "Extension" : extensionName
		case .switchToTab(let spaceName):
			return spaceName ?? "Switch to Tab"
		case .action, .web, .search:
			return nil
		}
	}

	private var showsArrowBadge: Bool {
		if case .switchToTab = suggestion.kind {
			return true
		}
		return false
	}

	var body: some View {
		Button { model.choose(index) } label: {
			HStack(spacing: 10) {
				leadingIconView
					.accessibilityHidden(true)

				if let focusSpace = focusSpacePayload {
					focusSpaceLabel(focusSpace)
						.frame(maxWidth: .infinity, alignment: .leading)
				} else if let splitPanes = suggestion.splitPanes, splitPanes.count >= 2 {
					splitTitleLabel(for: splitPanes)
						.frame(maxWidth: .infinity, alignment: .leading)
				} else {
					standardTitleLabel(detail: resolvedDetail)
						.font(.system(
							size: SidebarInlineURLBarView.suggestionFontSize,
							weight: selected ? .medium : .regular
						))
						.lineLimit(1)
						.truncationMode(.tail)
						.frame(maxWidth: .infinity, alignment: .leading)
				}

				if let badge = trailingBadgeText {
					HStack(spacing: 8) {
						Text(badge)
							.font(.system(size: 13, weight: selected ? .semibold : .medium))
							.foregroundColor(Color(nsColor: selected
								? selectionStyle.rowText.withAlphaComponent(0.96)
								: ArcCommandBarStyle.accessoryForeground(isDark: colors.isDark)))
							.lineLimit(1)
						if showsArrowBadge {
							Image(systemName: "arrow.right")
								.font(.system(size: 12, weight: .semibold))
								.foregroundColor(Color(nsColor: selected
									? selectionStyle.arrowChipTint
									: model.unselectedArrowChipForegroundColor))
								.frame(
									width: CommandBarSuggestionRow.arrowChipSize,
									height: CommandBarSuggestionRow.arrowChipSize
								)
								.background(
									RoundedRectangle(
										cornerRadius: CommandBarSuggestionRow.arrowChipCornerRadius,
										style: .continuous
									)
									.fill(selected ? Color.white : Color(nsColor: model.unselectedArrowChipFillColor))
								)
						}
					}
					.padding(.horizontal, showsArrowBadge ? 0 : 7)
					.padding(.vertical, showsArrowBadge ? 0 : 2)
					.background(
						Group {
							if !showsArrowBadge {
								Capsule().fill(Color(nsColor: ArcCommandBarStyle.accessoryBackground(isDark: colors.isDark)))
							}
						}
					)
				}
			}
			.padding(.horizontal, SidebarInlineURLBarView.rowHorizontalPadding)
			.frame(height: SidebarInlineURLBarView.suggestionRowHeight)
			.background(
				RoundedRectangle(cornerRadius: SidebarInlineURLBarView.rowCornerRadius, style: .continuous)
					.fill(rowBackgroundFill)
			)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.frame(height: SidebarInlineURLBarView.suggestionRowOuterHeight)
		.onHover { inside in
			// Original Arc parity: pointer hover renders subtle row feedback only
			// and never yanks keyboard primary selection away from the active row.
			if inside {
				hoverState.hoveredIndex = index
			} else if hoverState.hoveredIndex == index {
				hoverState.hoveredIndex = nil
			}
		}
		.accessibilityLabel(accessibilityText)
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	@ViewBuilder
	private var leadingIconView: some View {
		if let splitPanes = suggestion.splitPanes, splitPanes.count >= 2 {
			splitFaviconBadge(for: splitPanes)
		} else if focusSpacePayload == nil, let image = model.favicon(for: suggestion.faviconKey) {
			Image(nsImage: image)
				.renderingMode(.original)
				.resizable()
				.interpolation(.high)
				.scaledToFit()
				.frame(
					width: SidebarInlineURLBarView.faviconImageSize,
					height: SidebarInlineURLBarView.faviconImageSize
				)
				.frame(
					width: SidebarInlineURLBarView.faviconBadgeSize,
					height: SidebarInlineURLBarView.faviconBadgeSize
				)
				.background(
					RoundedRectangle(
						cornerRadius: SidebarInlineURLBarView.faviconBadgeCornerRadius,
						style: .continuous
					)
					.fill(selected ? Color.white : Color.clear)
				)
				.clipShape(
					RoundedRectangle(
						cornerRadius: SidebarInlineURLBarView.faviconBadgeCornerRadius,
						style: .continuous
					)
				)
		} else {
			Image(systemName: fallbackSymbol(for: suggestion))
				.font(.system(size: 14, weight: .regular))
				.foregroundColor(Color(nsColor: selected
					? selectionStyle.rowText.withAlphaComponent(0.94)
					: secondaryTextColor))
				.frame(
					width: SidebarInlineURLBarView.faviconBadgeSize,
					height: SidebarInlineURLBarView.faviconBadgeSize
				)
		}
	}

	@ViewBuilder
	private func focusSpaceLabel(_ payload: FocusSpaceSuggestionPayload) -> some View {
		let spaceDotColor: Color = {
			if let nsColor = SidebarAppearance.color(fromHex: payload.swatchHex) {
				return Color(nsColor: nsColor)
			}
			return Color(nsColor: selected ? selectionStyle.rowText.withAlphaComponent(0.85) : secondaryTextColor)
		}()
		let pillFill: Color = {
			if selected {
				return Color.white.opacity(0.20)
			}
			return Color(nsColor: ArcCommandBarStyle.accessoryBackground(isDark: colors.isDark))
		}()
		HStack(spacing: 8) {
			Text("Focus on")
				.font(.system(
					size: SidebarInlineURLBarView.suggestionFontSize,
					weight: selected ? .medium : .regular
				))
				.foregroundColor(Color(nsColor: selected ? selectionStyle.rowText : primaryTextColor))
				.lineLimit(1)

			HStack(spacing: 5) {
				let trimmedIcon = payload.iconName.trimmingCharacters(in: .whitespacesAndNewlines)
				if !trimmedIcon.isEmpty {
					SidebarSpaceIconView(
						iconName: trimmedIcon,
						size: 11,
						weight: .semibold,
						color: spaceDotColor
					)
					.frame(minWidth: 12, minHeight: 13)
				} else {
					Circle()
						.fill(spaceDotColor)
						.frame(width: 8, height: 8)
				}
				Text(payload.spaceName)
					.font(.system(size: 13, weight: .medium))
					.foregroundColor(Color(nsColor: selected
						? selectionStyle.rowText
						: primaryTextColor))
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 3)
			.background(
				RoundedRectangle(cornerRadius: 6, style: .continuous)
					.fill(pillFill)
			)
		}
	}

	private func standardTitleLabel(detail: String) -> Text {
		var title = AttributedString(suggestion.title)
		title.foregroundColor = Color(nsColor: selected ? selectionStyle.rowText : primaryTextColor)
		if !detail.isEmpty {
			var suffix = AttributedString(" — " + detail)
			suffix.foregroundColor = Color(nsColor: selected
				? selectionStyle.rowSecondaryText
				: secondaryTextColor)
			title.append(suffix)
		}
		return Text(title)
	}

	@ViewBuilder
	private func splitFaviconBadge(for splitPanes: [CommandBarSplitPaneSummary]) -> some View {
		let pair = Array(splitPanes.prefix(2))
		HStack(spacing: 0) {
			ForEach(Array(pair.enumerated()), id: \.offset) { offset, pane in
				if offset > 0 {
					Rectangle()
						.fill(Color.black.opacity(0.20))
						.frame(width: 0.75, height: 18)
				}
				Group {
					if let image = model.favicon(for: pane.faviconKey) {
						Image(nsImage: image)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: 11, height: 11)
					} else {
						Image(systemName: "globe")
							.font(.system(size: 9.5, weight: .regular))
							.foregroundColor(Color.black.opacity(0.55))
					}
				}
				.frame(width: 15, height: 22)
			}
		}
		.frame(width: 31, height: 22)
		.background(
			RoundedRectangle(cornerRadius: 6, style: .continuous)
				.fill(Color.white.opacity(selected ? 0.98 : 0.92))
		)
		.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
	}

	@ViewBuilder
	private func splitTitleLabel(for splitPanes: [CommandBarSplitPaneSummary]) -> some View {
		let textColor = Color(nsColor: selected ? selectionStyle.rowText : primaryTextColor)
		let dividerColor = Color(
			nsColor: selected
				? selectionStyle.rowText.withAlphaComponent(0.32)
				: secondaryTextColor
		)
		HStack(spacing: 7) {
			ForEach(Array(splitPanes.enumerated()), id: \.offset) { offset, pane in
				if offset > 0 {
					Rectangle()
						.fill(dividerColor)
						.frame(width: 1, height: 13)
				}
				Text(pane.title)
					.font(.system(size: SidebarInlineURLBarView.suggestionFontSize, weight: .medium))
					.foregroundColor(textColor)
					.lineLimit(1)
					.truncationMode(.tail)
			}
		}
	}

	private var accessibilityText: String {
		var parts = [suggestion.title]
		if !resolvedDetail.isEmpty {
			parts.append(resolvedDetail)
		}
		if let badge = trailingBadgeText {
			parts.append(badge)
		}
		return parts.joined(separator: ", ")
	}

	private func fallbackSymbol(for suggestion: CommandBarSuggestion) -> String {
		switch suggestion.kind {
		case .web:
			if let category = suggestion.matchCategory {
				switch category {
				case .history:
					return "clock"
				case .search:
					return "magnifyingglass"
				case .url, .bookmark:
					return "globe"
				case .other:
					return suggestion.usesClockFallbackIcon ? "clock" : "globe"
				}
			}
			return suggestion.usesClockFallbackIcon ? "clock" : "globe"
		case .search:
			return "magnifyingglass"
		case .extensionOmnibox:
			return "puzzlepiece.extension"
		case .archive:
			return "archivebox"
		case .switchToTab:
			return "macwindow"
		case .action(let symbol):
			return symbol
		}
	}
}
