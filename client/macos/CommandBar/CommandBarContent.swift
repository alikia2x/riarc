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
								row(suggestion, index: index).id(index)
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

	private func label(_ suggestion: CommandBarSuggestion, selected: Bool) -> Text {
		var title = AttributedString(suggestion.title)
		title.foregroundColor = Color(nsColor: selected ? colors.commandText : colors.text)
		if !suggestion.detail.isEmpty {
			var detail = AttributedString(" — " + suggestion.detail)
			detail.foregroundColor = Color(nsColor: colors.mutedText)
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
		}
	}

	private func row(_ suggestion: CommandBarSuggestion, index: Int) -> some View {
		let selected = index == model.snapshot.selected
		return Button { model.choose(index) } label: {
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
							.font(.system(size: 16, weight: .regular))
							.foregroundColor(Color(nsColor: colors.secondaryText))
					}
				}
				.frame(width: 18, height: 18)
				.accessibilityHidden(true)
				label(suggestion, selected: selected)
					.font(.system(size: 14, weight: .medium))
					.lineLimit(1).truncationMode(.tail)
					.frame(maxWidth: .infinity, alignment: .leading)
				if suggestion.kind == .archive {
					Text("Archived")
						.font(.system(size: 10.5, weight: .medium))
						.foregroundColor(Color(nsColor: colors.secondaryText))
						.padding(.horizontal, 7)
						.padding(.vertical, 2)
						.background(
							Capsule()
								.fill(Color(nsColor: colors.hover))
						)
				}
			}
			.padding(.horizontal, 14)
			.frame(height: 46)
			.background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color(nsColor: colors.commandSelection) : .clear))
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.frame(height: 50)
		.onHover { inside in if inside { model.select(index) } }
		.accessibilityLabel(
			suggestion.title
				+ (suggestion.detail.isEmpty ? "" : " — " + suggestion.detail)
				+ (suggestion.kind == .archive ? ", Archived" : "")
		)
		.accessibilityAddTraits(selected ? .isSelected : [])
	}
}
