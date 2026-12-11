import AppKit
import SwiftUI

struct CommandBarContent: View {
	@ObservedObject var model: CommandBarViewModel
	@FocusState private var inputFocused: Bool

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
				TextField("Search or enter URL...", text: $model.text)
					.textFieldStyle(.plain)
					.font(.system(size: 18, weight: .medium))
					.foregroundColor(Color(nsColor: colors.commandText))
					.focused($inputFocused)
					.onSubmit { model.submit() }
					.onChange(of: model.text) { _, value in model.textChanged(value) }
					.onExitCommand {
						if model.hasMarkedText?() != true { model.onDismiss?() }
					}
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
					.onChange(of: model.snapshot.selected) { _, index in proxy.scrollTo(index) }
					.onChange(of: model.snapshot.revision) { _, _ in proxy.scrollTo(model.snapshot.selected) }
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
		.onChange(of: model.presentationID) { _, _ in inputFocused = true }
		.onChange(of: model.isPresented) { _, presented in inputFocused = presented }
		.onChange(of: inputFocused) { _, focused in
			if focused { model.onFocus?() }
		}
		.onAppear { inputFocused = model.isPresented }
	}
}

struct CommandBarSuggestionRow: View {
	@ObservedObject var model: CommandBarViewModel
	let suggestion: CommandBarSuggestion
	let index: Int
	var rowHeight: CGFloat = 46
	var outerHeight: CGFloat = 50

	private var colors: BrowserColors { model.colors }
	private var selected: Bool { index == model.snapshot.selected }

	private var trailingBadgeText: String? {
		switch suggestion.kind {
		case .archive:
			return "Archived"
		case .switchToTab(let spaceName):
			return spaceName ?? "Switch to Tab"
		case .action:
			return "Action"
		case .web, .search:
			return nil
		}
	}

	private var showsArrowBadge: Bool {
		switch suggestion.kind {
		case .switchToTab, .action:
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
					} else {
						Image(systemName: fallbackSymbol(for: suggestion.kind))
							.font(.system(size: 15, weight: .regular))
							.foregroundColor(Color(nsColor: selected ? model.selectionTextColor.withAlphaComponent(0.85) : colors.secondaryText))
					}
				}
				.frame(width: 18, height: 18)
				.accessibilityHidden(true)

				label(suggestion, selected: selected)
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
								.foregroundColor(Color(nsColor: selected ? model.selectionFillColor : colors.secondaryText))
								.frame(width: 20, height: 20)
								.background(
									RoundedRectangle(cornerRadius: 5)
										.fill(selected ? Color(nsColor: model.selectionTextColor) : Color.clear)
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
			.padding(.horizontal, 14)
			.frame(height: rowHeight)
			.background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color(nsColor: model.selectionFillColor) : .clear))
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
		if !suggestion.detail.isEmpty {
			parts.append(suggestion.detail)
		}
		if let badge = trailingBadgeText {
			parts.append(badge)
		}
		return parts.joined(separator: ", ")
	}

	private func label(_ suggestion: CommandBarSuggestion, selected: Bool) -> Text {
		var title = AttributedString(suggestion.title)
		title.foregroundColor = Color(nsColor: selected ? model.selectionTextColor : colors.text)
		if !suggestion.detail.isEmpty {
			var detail = AttributedString(" — " + suggestion.detail)
			detail.foregroundColor = Color(nsColor: selected ? model.selectionTextColor.withAlphaComponent(0.72) : colors.mutedText)
			title.append(detail)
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
