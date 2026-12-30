import AppKit
import SwiftUI

struct CommandBarContent: View {
	@ObservedObject var model: CommandBarViewModel

	private var colors: BrowserColors { model.colors }
	private var primaryTextColor: NSColor { ArcCommandBarStyle.primaryText(isDark: colors.isDark) }
	private var secondaryTextColor: NSColor { ArcCommandBarStyle.secondaryText(isDark: colors.isDark) }
	private var accessoryTextColor: NSColor { ArcCommandBarStyle.accessoryForeground(isDark: colors.isDark) }

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: ArcCommandBarStyle.inputIconToTextSpacing) {
				Group {
					switch model.resolvedLeadingIcon {
					case .favicon(let image):
						Image(nsImage: image)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.clipShape(RoundedRectangle(cornerRadius: ArcCommandBarStyle.suggestionFaviconCornerRadius, style: .continuous))
					case .symbol(let symbolName):
						Image(systemName: symbolName)
							.font(.system(size: 15, weight: .regular))
							.foregroundColor(Color(nsColor: secondaryTextColor))
					}
				}
				.frame(width: ArcCommandBarStyle.inputLeadingIconSize, height: ArcCommandBarStyle.inputLeadingIconSize)
				.accessibilityHidden(true)
				if let engine = model.activeSiteSearch {
					Button {
						model.clearSiteSearch()
					} label: {
						HStack(spacing: 5) {
							Text("Search \(engine.name)")
								.font(.system(size: 13.5, weight: .semibold))
								.foregroundColor(Color(nsColor: model.selectionTextColor))
								.lineLimit(1)
							Image(systemName: "xmark")
								.font(.system(size: 9.5, weight: .bold))
								.foregroundColor(Color(nsColor: model.selectionTextColor).opacity(0.78))
						}
						.padding(.horizontal, 9)
						.padding(.vertical, 4)
						.background(
							RoundedRectangle(cornerRadius: 7, style: .continuous)
								.fill(Color(nsColor: model.selectionFillColor))
						)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.fixedSize()
					.accessibilityLabel("Exit \(engine.name) site search")
				}
				CommandBarInputField(
					text: $model.text,
					inlineCompletionSuffix: model.inlineCompletionSuffix,
					placeholder: model.effectivePlaceholder,
					placeholderColor: secondaryTextColor,
					font: .systemFont(ofSize: 18, weight: .medium),
					textColor: primaryTextColor,
					selectionFillColor: model.inputSelectionFillColor,
					selectionTextColor: model.inputSelectionTextColor,
					presentationID: model.presentationID,
					isPresented: model.isPresented,
					onTextChanged: { value in model.textChanged(value) },
					onTextChangedWithDeletion: { value, isDeleting in model.textChanged(value, isDeleting: isDeleting) },
					onCommitInlineCompletion: { model.commitInlineCompletionIfPresent() },
					onClearInlineCompletion: { model.clearInlineCompletion() },
					onActivateSiteSearch: { model.activateSiteSearchIfAvailable() },
					onClearSiteSearch: { model.clearSiteSearch() },
					isSiteSearchActive: model.activeSiteSearch != nil,
					onMoveSelection: { delta in model.moveSelection(by: delta) },
					onSubmit: { model.submit() },
					onSubmitWithDisposition: { disposition in model.submit(disposition: disposition) },
					onCancel: { model.onDismiss?() },
					onFieldReady: { field in model.onFieldReady?(field) }
				)
				.frame(minHeight: 24, maxHeight: 26)
				if let candidate = model.candidateSiteSearchEngine {
					Button {
						_ = model.activateSiteSearchIfAvailable()
					} label: {
						HStack(spacing: 5) {
							Text("Tab")
								.font(.system(size: 10.5, weight: .semibold, design: .rounded))
								.foregroundColor(Color(nsColor: accessoryTextColor))
								.padding(.horizontal, 5)
								.padding(.vertical, 2)
								.background(
									RoundedRectangle(cornerRadius: 4, style: .continuous)
										.fill(Color(nsColor: colors.isDark
											? NSColor.white.withAlphaComponent(0.10)
											: ArcCommandBarStyle.accessoryBackground(isDark: false)))
								)
							Text("Search \(candidate.name)")
								.font(.system(size: 12, weight: .medium))
								.foregroundColor(Color(nsColor: accessoryTextColor))
								.lineLimit(1)
						}
						.padding(.horizontal, 7)
						.padding(.vertical, 3)
						.background(
							RoundedRectangle(cornerRadius: 7, style: .continuous)
								.fill(Color(nsColor: colors.isDark
									? NSColor.white.withAlphaComponent(0.08)
									: ArcCommandBarStyle.accessoryBackground(isDark: false)))
						)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.fixedSize()
					.accessibilityLabel("Press Tab to search \(candidate.name)")
				}
			}
			.padding(.leading, 26)
			.padding(.trailing, 20)
			.frame(height: ArcCommandBarStyle.commandBarInputHeight)

			if !model.snapshot.suggestions.isEmpty && model.listHeight > 0 {
				Rectangle()
					.fill(Color(nsColor: ArcCommandBarStyle.hairlineDivider(isDark: colors.isDark)))
					.frame(height: 0.5)
					.padding(.horizontal, ArcCommandBarStyle.hairlineHorizontalInset)
				ScrollViewReader { proxy in
					ScrollView(.vertical, showsIndicators: false) {
						VStack(spacing: 0) {
							ForEach(Array(model.snapshot.suggestions.enumerated()), id: \.offset) { index, suggestion in
								CommandBarSuggestionRow(
									model: model,
									suggestion: suggestion,
									index: index,
									rowHeight: ArcCommandBarStyle.suggestionRowInnerHeight,
									outerHeight: CommandBarView.rowOuterHeight,
									cornerRadius: ArcCommandBarStyle.suggestionPillCornerRadius,
									rowHorizontalPadding: ArcCommandBarStyle.suggestionRowHorizontalPadding
								)
								.id(index)
							}
						}
					}
					.onValueChange(of: model.snapshot.scrollToken) { _ in
						proxy.scrollTo(model.snapshot.selected)
					}
				}
				.frame(height: model.listHeight)
				.padding(.horizontal, ArcCommandBarStyle.suggestionListHorizontalPadding)
				.padding(.top, 6.5)
				.padding(.bottom, 8)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.transaction { $0.animation = nil }
	}
}

struct CommandBarSuggestionRow: View {
	static let faviconBadgeSize: CGFloat = ArcCommandBarStyle.suggestionFaviconSize
	static let faviconBadgeCornerRadius: CGFloat = ArcCommandBarStyle.suggestionFaviconCornerRadius
	static let arrowChipSize: CGFloat = 24
	static let arrowChipCornerRadius: CGFloat = 6

	@ObservedObject var model: CommandBarViewModel
	let suggestion: CommandBarSuggestion
	let index: Int
	var rowHeight: CGFloat = ArcCommandBarStyle.suggestionRowInnerHeight
	var outerHeight: CGFloat = ArcCommandBarStyle.suggestionRowOuterHeight
	var cornerRadius: CGFloat = ArcCommandBarStyle.suggestionPillCornerRadius
	var rowHorizontalPadding: CGFloat = ArcCommandBarStyle.suggestionRowHorizontalPadding
	var faviconBadgeSize: CGFloat = CommandBarSuggestionRow.faviconBadgeSize
	var faviconBadgeCornerRadius: CGFloat = CommandBarSuggestionRow.faviconBadgeCornerRadius
	var faviconImageSize: CGFloat = 18
	var titleFontSize: CGFloat = 14
	var titleWeightWhenSelected: Font.Weight = .medium
	var titleWeightWhenUnselected: Font.Weight = .regular
	var showsSelectedRowBorder: Bool = false
	var showsWhiteIconBackingOnFavicon: Bool = true
	var showsSwitchToTabBadge: Bool = true
	var detailOverride: String? = nil
	var useExplicitDetailOverride: Bool = false
	@State private var isHovered = false

	private var colors: BrowserColors { model.colors }
	private var primaryTextColor: NSColor { ArcCommandBarStyle.primaryText(isDark: colors.isDark) }
	private var secondaryTextColor: NSColor { ArcCommandBarStyle.secondaryText(isDark: colors.isDark) }
	private var accessoryTextColor: NSColor { ArcCommandBarStyle.accessoryForeground(isDark: colors.isDark) }
	private var selected: Bool { index == model.snapshot.selected }

	private var rowBackgroundFill: Color {
		if selected {
			return Color(nsColor: model.selectionFillColor)
		}
		if isHovered {
			return Color(nsColor: ArcCommandBarStyle.rowHoverFill(isDark: colors.isDark))
		}
		return .clear
	}

	private var resolvedDetail: String {
		if useExplicitDetailOverride {
			return detailOverride ?? ""
		}
		if case .switchToTab = suggestion.kind, showsSwitchToTabBadge {
			return ""
		}
		return suggestion.detail
	}

	var trailingBadgeText: String? {
		switch suggestion.kind {
		case .archive:
			return "Archived"
		case .extensionOmnibox(let extensionName):
			return extensionName.isEmpty ? "Extension" : extensionName
		case .switchToTab(let spaceName):
			guard showsSwitchToTabBadge else { return nil }
			return spaceName ?? "Switch to Tab"
		case .action, .web, .search:
			return nil
		}
	}

	var showsArrowBadge: Bool {
		switch suggestion.kind {
		case .switchToTab:
			return showsSwitchToTabBadge
		case .action, .web, .search, .extensionOmnibox, .archive:
			return false
		}
	}

	var body: some View {
		Button { model.choose(index) } label: {
			HStack(spacing: 10) {
				Group {
					if let splitPanes = suggestion.splitPanes, splitPanes.count >= 2 {
						splitFaviconBadge(for: splitPanes)
					} else if let image = model.favicon(for: suggestion.faviconKey) {
						Image(nsImage: image)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: faviconImageSize, height: faviconImageSize)
							.frame(width: faviconBadgeSize, height: faviconBadgeSize)
							.background(
								RoundedRectangle(cornerRadius: faviconBadgeCornerRadius, style: .continuous)
									.fill(showsWhiteIconBackingOnFavicon && selected ? Color.white : Color.clear)
							)
							.clipShape(RoundedRectangle(cornerRadius: faviconBadgeCornerRadius, style: .continuous))
					} else {
						Image(systemName: fallbackSymbol(for: suggestion))
							.font(.system(size: min(14.0, titleFontSize), weight: .regular))
							.foregroundColor(Color(nsColor: selected ? model.selectionTextColor.withAlphaComponent(0.92) : secondaryTextColor))
							.frame(width: faviconBadgeSize, height: faviconBadgeSize)
					}
				}
				.accessibilityHidden(true)

				if let splitPanes = suggestion.splitPanes, splitPanes.count >= 2 {
					splitTitleLabel(for: splitPanes, selected: selected)
						.frame(maxWidth: .infinity, alignment: .leading)
				} else {
					label(suggestion, detail: resolvedDetail, selected: selected)
						.font(.system(size: titleFontSize, weight: selected ? titleWeightWhenSelected : titleWeightWhenUnselected))
						.lineLimit(1).truncationMode(.tail)
						.frame(maxWidth: .infinity, alignment: .leading)
				}

				if let badge = trailingBadgeText {
					HStack(spacing: 8) {
						Text(badge)
							.font(.system(size: 13, weight: selected ? .semibold : .medium))
							.foregroundColor(Color(nsColor: selected
								? model.selectionTextColor.withAlphaComponent(0.96)
								: ArcCommandBarStyle.accessoryForeground(isDark: colors.isDark)))
							.lineLimit(1)
						if showsArrowBadge {
							Image(systemName: "arrow.right")
								.font(.system(size: 12, weight: .semibold))
								.foregroundColor(Color(nsColor: selected ? model.selectionArrowTintColor : model.unselectedArrowChipForegroundColor))
								.frame(width: Self.arrowChipSize, height: Self.arrowChipSize)
								.background(
									RoundedRectangle(cornerRadius: Self.arrowChipCornerRadius, style: .continuous)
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
			.padding(.horizontal, rowHorizontalPadding)
			.frame(height: rowHeight)
			.background(
				RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
					.fill(rowBackgroundFill)
			)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.frame(height: outerHeight)
		.onHover { inside in
			isHovered = inside
			if inside { model.hoverSelect(index) }
		}
		.accessibilityLabel(accessibilityText)
		.accessibilityAddTraits(selected ? .isSelected : [])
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

	private func label(_ suggestion: CommandBarSuggestion, detail: String, selected: Bool) -> Text {
		var title = AttributedString(suggestion.title)
		title.foregroundColor = Color(nsColor: selected ? model.selectionTextColor : primaryTextColor)
		if !detail.isEmpty {
			var suffix = AttributedString(" — " + detail)
			suffix.foregroundColor = Color(nsColor: selected ? model.selectionSecondaryTextColor : secondaryTextColor)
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
	private func splitTitleLabel(for splitPanes: [CommandBarSplitPaneSummary], selected: Bool) -> some View {
		let textColor = Color(nsColor: selected ? model.selectionTextColor : primaryTextColor)
		let dividerColor = Color(
			nsColor: selected
				? model.selectionTextColor.withAlphaComponent(0.32)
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
					.font(.system(size: 14, weight: .medium))
					.foregroundColor(textColor)
					.lineLimit(1)
					.truncationMode(.tail)
			}
		}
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
