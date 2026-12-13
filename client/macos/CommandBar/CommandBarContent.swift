import AppKit
import SwiftUI

struct CommandBarContent: View {
	@ObservedObject var model: CommandBarViewModel

	private var colors: BrowserColors { model.colors }

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 11) {
				Group {
					if let favicon = model.favicon {
						Image(nsImage: favicon).resizable().scaledToFit()
					} else {
						Image(systemName: model.newTab ? "magnifyingglass" : "globe")
							.font(.system(size: 16, weight: .regular))
							.foregroundColor(Color(nsColor: colors.secondaryText))
					}
				}
				.frame(width: 18, height: 18)
				.accessibilityHidden(true)
				CommandBarInputField(
					text: $model.text,
					placeholder: "Search or enter URL...",
					font: .systemFont(ofSize: 18, weight: .medium),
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
				.frame(minHeight: 24, maxHeight: 26)
			}
			.padding(.horizontal, 22)
			.frame(height: 64)

			if !model.snapshot.suggestions.isEmpty {
				Rectangle().fill(Color(nsColor: colors.border))
					.frame(height: 0.5).padding(.horizontal, 11)
				ScrollViewReader { proxy in
					ScrollView(.vertical) {
						VStack(spacing: 0) {
							ForEach(Array(model.snapshot.suggestions.enumerated()), id: \.offset) { index, suggestion in
								CommandBarSuggestionRow(model: model, suggestion: suggestion, index: index, rowHeight: 46, outerHeight: 50)
									.id(index)
							}
						}
					}
					.onValueChange(of: model.snapshot.selected) { index in proxy.scrollTo(index) }
					.onValueChange(of: model.snapshot.revision) { _ in proxy.scrollTo(model.snapshot.selected) }
				}
				.frame(height: model.listHeight)
				.padding(.horizontal, 9)
				.padding(.top, 6.5)
				.padding(.bottom, 8)
			}
		}
		.background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: colors.commandGlassTint)))
		.overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: colors.commandBorder), lineWidth: 1))
		.padding(48)
		.transaction { $0.animation = nil }
	}
}

struct CommandBarSuggestionRow: View {
	@ObservedObject var model: CommandBarViewModel
	let suggestion: CommandBarSuggestion
	let index: Int
	var rowHeight: CGFloat = 46
	var outerHeight: CGFloat = 50
	var cornerRadius: CGFloat = 7
	var showsWhiteIconBackingOnFavicon: Bool = true
	var showsSwitchToTabBadge: Bool = true
	var detailOverride: String? = nil
	var useExplicitDetailOverride: Bool = false

	private var colors: BrowserColors { model.colors }
	private var selected: Bool { index == model.snapshot.selected }

	private var resolvedDetail: String {
		if useExplicitDetailOverride {
			return detailOverride ?? ""
		}
		if case .switchToTab = suggestion.kind, showsSwitchToTabBadge {
			return ""
		}
		return suggestion.detail
	}

	private var trailingBadgeText: String? {
		switch suggestion.kind {
		case .archive:
			return "Archived"
		case .switchToTab(let spaceName):
			guard showsSwitchToTabBadge else { return nil }
			return spaceName ?? "Switch to Tab"
		case .action:
			return "Action"
		case .web, .search:
			return nil
		}
	}

	private var showsArrowBadge: Bool {
		switch suggestion.kind {
		case .switchToTab:
			return showsSwitchToTabBadge
		case .action:
			return true
		case .web, .search, .archive:
			return false
		}
	}

	var body: some View {
		Button { model.choose(index) } label: {
			HStack(spacing: 10) {
				Group {
					if let image = model.favicon(for: suggestion.faviconKey) {
						Image(nsImage: image)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: 16, height: 16)
							.frame(width: 22, height: 22)
							.background(
								RoundedRectangle(cornerRadius: 6)
									.fill(showsWhiteIconBackingOnFavicon ? Color.white : Color.clear)
							)
							.clipShape(RoundedRectangle(cornerRadius: 6))
					} else {
						Image(systemName: fallbackSymbol(for: suggestion.kind))
							.font(.system(size: 14.5, weight: .regular))
							.foregroundColor(Color(nsColor: selected ? model.selectionTextColor.withAlphaComponent(0.88) : colors.secondaryText))
							.frame(width: 22, height: 22)
					}
				}
				.accessibilityHidden(true)

				label(suggestion, detail: resolvedDetail, selected: selected)
					.font(.system(size: 14, weight: .medium))
					.lineLimit(1).truncationMode(.tail)
					.frame(maxWidth: .infinity, alignment: .leading)

				if let badge = trailingBadgeText {
					HStack(spacing: 6) {
						Text(badge)
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(Color(nsColor: selected ? model.selectionTextColor.withAlphaComponent(0.92) : colors.secondaryText))
							.lineLimit(1)
						if showsArrowBadge {
							Image(systemName: "arrow.right")
								.font(.system(size: 10.5, weight: .semibold))
								.foregroundColor(Color(nsColor: selected ? BrowserColors(isDark: false).text : colors.secondaryText))
								.frame(width: 20, height: 20)
								.background(
									RoundedRectangle(cornerRadius: 5)
										.fill(selected ? Color.white : Color.clear)
								)
						}
					}
					.padding(.horizontal, showsArrowBadge ? 0 : 7)
					.padding(.vertical, showsArrowBadge ? 0 : 2)
					.background(
						Group {
							if !showsArrowBadge {
								Capsule().fill(Color(nsColor: colors.hover))
							}
						}
					)
				}
			}
			.padding(.horizontal, 12)
			.frame(height: rowHeight)
			.background(RoundedRectangle(cornerRadius: cornerRadius).fill(selected ? Color(nsColor: model.selectionFillColor) : .clear))
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.frame(height: outerHeight)
		.onHover { inside in if inside { model.select(index) } }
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
		title.foregroundColor = Color(nsColor: selected ? model.selectionTextColor : colors.text)
		if !detail.isEmpty {
			var suffix = AttributedString(" — " + detail)
			suffix.foregroundColor = Color(nsColor: selected ? model.selectionTextColor.withAlphaComponent(0.72) : colors.mutedText)
			title.append(suffix)
		}
		return Text(title)
	}

	private func fallbackSymbol(for kind: CommandBarSuggestionKind) -> String {
		switch kind {
		case .web:
			return "globe"
		case .search:
			return "magnifyingglass"
		case .archive:
			return "archivebox"
		case .switchToTab:
			return "macwindow"
		case .action(let symbol):
			return symbol
		}
	}
}
