import AppKit
import SwiftUI

final class SidebarInlineURLBarView: NSView {
	weak var delegate: CommandBarDelegate?
	var onPresentationChanged: ((Bool) -> Void)?
	var onOutsideMouseDown: ((NSPoint) -> Void)?
	static let panelRadius: CGFloat = 14
	static let panelBorderWidth: CGFloat = 1
	static let compactEmptyWidth: CGFloat = 340
	static let preferredWidth: CGFloat = 520
	static let inputRowHeight: CGFloat = 46
	static let inputTopPadding: CGFloat = 4
	static let suggestionRowHeight: CGFloat = 44
	static let suggestionRowOuterHeight: CGFloat = 46
	static let listHorizontalPadding: CGFloat = 10
	static let listTopPadding: CGFloat = 6
	static let listBottomPadding: CGFloat = 10
	static let rowHorizontalPadding: CGFloat = 10
	static let rowCornerRadius: CGFloat = 10
	static let faviconBadgeSize: CGFloat = 28
	static let faviconBadgeCornerRadius: CGFloat = 7
	static let faviconImageSize: CGFloat = 18
	static let inputLeadingPadding: CGFloat = 20
	static let inputTrailingPadding: CGFloat = 16
	static let inputIconSize: CGFloat = 17
	static let inputFontSize: CGFloat = 14
	static let suggestionFontSize: CGFloat = 14
	let model: CommandBarViewModel
	private let content: NSHostingView<SidebarInlineURLBarContent>
	private let panel = NSView()
	let glass = NSVisualEffectView()
	private let tintView = NSView()
	let panelContent = NSView()
	private weak var inputField: NSTextField?
	private var anchorRect: NSRect?
	private(set) var panelFrame = NSRect.zero
	var selectedSuggestion: Int { model.snapshot.selected }
	var hasExplicitSelection: Bool { model.snapshot.explicitSelection }
	var queryText: String { model.text }

	override init(frame: NSRect) {
		let model = CommandBarViewModel()
		self.model = model
		content = NSHostingView(rootView: SidebarInlineURLBarContent(model: model))
		super.init(frame: frame)
		wantsLayer = true
		if #available(macOS 14.0, *) {
			clipsToBounds = false
		}
		layer?.masksToBounds = false
		isHidden = true

		panel.wantsLayer = true
		if #available(macOS 14.0, *) {
			panel.clipsToBounds = false
		}
		panel.layer?.masksToBounds = false
		addSubview(panel)

		panelContent.wantsLayer = true
		panelContent.layer?.masksToBounds = true
		panelContent.layer?.cornerRadius = Self.panelRadius
		panelContent.layer?.cornerCurve = .continuous
		panelContent.layer?.borderWidth = Self.panelBorderWidth
		panel.addSubview(panelContent)

		glass.material = .hudWindow
		glass.blendingMode = .withinWindow
		glass.state = .active
		glass.autoresizingMask = [.width, .height]
		panelContent.addSubview(glass)

		tintView.wantsLayer = true
		tintView.autoresizingMask = [.width, .height]
		panelContent.addSubview(tintView)

		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		panelContent.addSubview(content)
		model.onChange = { [weak self] value in self?.textChanged(value) }
		model.onSubmit = { [weak self] in
			guard let self else { return }
			delegate?.commandBarSubmit(self.model.text, newTab: self.model.newTab)
		}
		model.onDismiss = { [weak self] in self?.dismiss() }
		model.onFieldReady = { [weak self] field in self?.inputField = field }
		model.hasMarkedText = { [weak self] in (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false }
		updateAppearance()
	}

	override var isHidden: Bool {
		didSet {
			if isHidden { model.isPresented = false }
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
		syncListHeight()
		needsLayout = true
		layoutSubtreeIfNeeded()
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

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: model.activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		let colors = BrowserColors(isDark: isDark)
		if model.colors.isDark != colors.isDark {
			model.colors = colors
		}
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if panelContent.appearance?.name != targetAppearance?.name {
			panelContent.appearance = targetAppearance
		}
		if glass.appearance?.name != targetAppearance?.name {
			glass.appearance = targetAppearance
		}
		if tintView.appearance?.name != targetAppearance?.name {
			tintView.appearance = targetAppearance
		}
		if content.appearance?.name != targetAppearance?.name {
			content.appearance = targetAppearance
		}
		panelContent.layer?.backgroundColor = NSColor.clear.cgColor
		tintView.layer?.backgroundColor = colors.inlineURLSurface.cgColor
		panelContent.layer?.borderColor = (isDark
			? NSColor(white: 1.0, alpha: 0.16)
			: NSColor(white: 0.0, alpha: 0.12)).cgColor
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = colors.commandShadowOpacity
		panel.layer?.shadowRadius = 24
		panel.layer?.shadowOffset = CGSize(width: 0, height: -8)
	}

	static func resolvedPanelWidth(
		forQueryText queryText: String,
		anchorRect: NSRect?,
		containerWidth: CGFloat
	) -> CGFloat {
		let anchorX = max(8, anchorRect?.minX ?? 8)
		let maxAvailable = max(240, containerWidth - anchorX - 16)
		let isEmpty = queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		let desiredWidth: CGFloat
		if isEmpty {
			let sidebarContextWidth = (anchorRect?.width ?? 264) + 76
			desiredWidth = min(max(300, sidebarContextWidth), 360)
		} else {
			desiredWidth = preferredWidth
		}
		return min(desiredWidth, maxAvailable)
	}

	private func computedListHeight(for size: NSSize) -> CGFloat {
		let anchorTopY = min(size.height - 12, anchorRect?.maxY ?? max(48, size.height - 48))
		let availableListHeight = anchorTopY
			- Self.inputTopPadding
			- Self.inputRowHeight
			- Self.listTopPadding
			- Self.listBottomPadding
			- 12
		return min(
			CGFloat(model.snapshot.suggestions.count) * Self.suggestionRowOuterHeight,
			max(0, availableListHeight)
		)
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
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		let anchorX = max(8, anchorRect?.minX ?? 8)
		let anchorTopY = min(bounds.height - 12, anchorRect?.maxY ?? max(48, bounds.height - 48))
		let width = Self.resolvedPanelWidth(
			forQueryText: model.text,
			anchorRect: anchorRect,
			containerWidth: bounds.width
		)
		let listHeight = computedListHeight(for: bounds.size)
		let height = model.snapshot.suggestions.isEmpty
			? (Self.inputTopPadding + Self.inputRowHeight + Self.inputTopPadding)
			: (Self.inputTopPadding + Self.inputRowHeight + Self.listTopPadding + listHeight + Self.listBottomPadding)
		panelFrame = NSRect(x: anchorX, y: max(12, anchorTopY - height), width: width, height: height)
		panel.frame = panelFrame
		panelContent.frame = panel.bounds
		glass.frame = panelContent.bounds
		tintView.frame = panelContent.bounds
		content.frame = panelContent.bounds
		panel.layer?.shadowPath = CGPath(
			roundedRect: panel.bounds,
			cornerWidth: Self.panelRadius,
			cornerHeight: Self.panelRadius,
			transform: nil
		)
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
		self.anchorRect = anchorRect
		isHidden = false
		model.show(newTab: newTab, text: value, favicon: favicon, theme: theme)
		updateAppearance()
		syncListHeight()
		needsLayout = true
		layoutSubtreeIfNeeded()
		CATransaction.commit()
		focusInput(initialValue: value)
		delegate?.commandBarChanged(value, cursorUTF8: value.utf8.count)
	}

	private func focusInput(initialValue: String) {
		let expectedPresentationID = model.presentationID
		let shouldSelectAll = !initialValue.isEmpty
		if let field = inputField {
			if field.stringValue != initialValue {
				field.stringValue = initialValue
			}
			_ = CommandBarInputField.focus(
				field,
				textColor: model.colors.commandText,
				selectionFillColor: model.selectionFillColor,
				selectionTextColor: model.selectionTextColor,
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
			_ = CommandBarInputField.focus(
				field,
				textColor: self.model.colors.commandText,
				selectionFillColor: self.model.selectionFillColor,
				selectionTextColor: self.model.selectionTextColor,
				selectAll: allowSelectAll,
				onlySelectIfFocusing: true
			)
		}
	}

	func dismiss() {
		isHidden = true
		delegate?.commandBarDismiss()
	}

	func hideSilently() {
		isHidden = true
		model.reset()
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

	private var colors: BrowserColors { model.colors }

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 8) {
				Group {
					switch model.resolvedLeadingIcon {
					case .favicon(let favicon):
						Image(nsImage: favicon)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: SidebarInlineURLBarView.inputIconSize, height: SidebarInlineURLBarView.inputIconSize)
							.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
					case .symbol(let symbolName):
						Image(systemName: symbolName)
							.font(.system(size: 13.5, weight: .regular))
							.foregroundColor(Color(nsColor: colors.secondaryText))
					}
				}
				.frame(width: SidebarInlineURLBarView.faviconBadgeSize, height: SidebarInlineURLBarView.faviconBadgeSize)
				.accessibilityHidden(true)

				CommandBarInputField(
					text: $model.text,
					placeholder: "Search or Enter URL...",
					font: .systemFont(ofSize: SidebarInlineURLBarView.inputFontSize, weight: .medium),
					textColor: colors.commandText,
					selectionFillColor: model.selectionFillColor,
					selectionTextColor: model.selectionTextColor,
					presentationID: model.presentationID,
					isPresented: model.isPresented,
					onTextChanged: { value in model.textChanged(value) },
					onMoveSelection: { delta in model.moveSelection(by: delta) },
					onSubmit: { model.submit() },
					onCancel: { model.onDismiss?() },
					onFieldReady: { field in model.onFieldReady?(field) }
				)
				.frame(minHeight: 19, maxHeight: 22)
			}
			.padding(.leading, SidebarInlineURLBarView.inputLeadingPadding)
			.padding(.trailing, SidebarInlineURLBarView.inputTrailingPadding)
			.frame(height: SidebarInlineURLBarView.inputRowHeight)
			.padding(.top, SidebarInlineURLBarView.inputTopPadding)

			if !model.snapshot.suggestions.isEmpty {
				ScrollViewReader { proxy in
					ScrollView(.vertical, showsIndicators: false) {
						VStack(spacing: 0) {
							ForEach(Array(model.snapshot.suggestions.enumerated()), id: \.offset) { index, suggestion in
								CommandBarSuggestionRow(
									model: model,
									suggestion: suggestion,
									index: index,
									rowHeight: SidebarInlineURLBarView.suggestionRowHeight,
									outerHeight: SidebarInlineURLBarView.suggestionRowOuterHeight,
									cornerRadius: SidebarInlineURLBarView.rowCornerRadius,
									rowHorizontalPadding: SidebarInlineURLBarView.rowHorizontalPadding,
									faviconBadgeSize: SidebarInlineURLBarView.faviconBadgeSize,
									faviconBadgeCornerRadius: SidebarInlineURLBarView.faviconBadgeCornerRadius,
									faviconImageSize: SidebarInlineURLBarView.faviconImageSize,
									titleFontSize: SidebarInlineURLBarView.suggestionFontSize,
									titleWeightWhenSelected: .medium,
									titleWeightWhenUnselected: .regular,
									showsSelectedRowBorder: false,
									showsWhiteIconBackingOnFavicon: true,
									showsSwitchToTabBadge: true,
									detailOverride: SidebarInlineURLBarView.disambiguatedDetail(
										at: index,
										in: model.snapshot.suggestions
									),
									useExplicitDetailOverride: true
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
