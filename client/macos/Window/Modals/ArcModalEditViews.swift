import AppKit
import SwiftUI

// MARK: - Edit Pinned URL Modal

struct EditPinnedURLModalView: View {
	let favicon: NSImage?
	let iconName: String?
	let onSave: (String) -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	@State private var draftURL: String

	init(
		initialURL: String,
		favicon: NSImage? = nil,
		iconName: String? = nil,
		onSave: @escaping (String) -> Void,
		onCancel: @escaping () -> Void
	) {
		self.favicon = favicon
		self.iconName = iconName
		self.onSave = onSave
		self.onCancel = onCancel
		self._draftURL = State(initialValue: initialURL)
	}

	static func normalizedURL(_ raw: String) -> String {
		raw.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private static let allowedExplicitSchemes: Set<String> = ["http", "https", "file", "chrome", "about"]

	private static func isValidHost(_ host: String) -> Bool {
		let lower = host.lowercased()
		guard !lower.isEmpty else { return false }
		if lower == "localhost" {
			return true
		}
		if lower.hasPrefix("[") && lower.hasSuffix("]") {
			return lower.count > 2
		}
		if lower.contains(":") {
			// IPv6 literal extracted by URLComponents
			return !lower.contains(where: \.isWhitespace)
		}
		guard !lower.hasPrefix("."), !lower.hasSuffix("."), !lower.contains("..") else {
			return false
		}
		if lower.contains(".") {
			let labels = lower.split(separator: ".", omittingEmptySubsequences: false)
			guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
			return labels.allSatisfy { label in
				!label.hasPrefix("-") && !label.hasSuffix("-") && label.allSatisfy { ch in
					ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-")
				}
			}
		}
		return false
	}

	static func validatedURL(_ raw: String) -> String? {
		let trimmed = normalizedURL(raw)
		guard !trimmed.isEmpty,
		      !trimmed.contains(where: \.isWhitespace) else {
			return nil
		}

		if let range = trimmed.range(of: ":") {
			let potentialScheme = String(trimmed[..<range.lowerBound]).lowercased()
			let afterColon = String(trimmed[range.upperBound...])
			let isSchemeSyntax = !potentialScheme.isEmpty
				&& potentialScheme.first?.isLetter == true
				&& potentialScheme.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == ".") }
			let looksLikeHostPort = potentialScheme == "localhost"
				|| (afterColon.first?.isNumber == true && !afterColon.hasPrefix("//"))

			if isSchemeSyntax && !looksLikeHostPort {
				guard allowedExplicitSchemes.contains(potentialScheme),
				      let components = URLComponents(string: trimmed) else {
					return nil
				}
				switch potentialScheme {
				case "http", "https":
					guard let host = components.host, isValidHost(host) else {
						return nil
					}
					return trimmed
				case "file":
					guard !components.path.isEmpty else { return nil }
					return trimmed
				case "chrome":
					guard let host = components.host, !host.isEmpty else { return nil }
					return trimmed
				case "about":
					guard !components.path.isEmpty else { return nil }
					return trimmed
				default:
					return nil
				}
			}
		}

		let lower = trimmed.lowercased()
		let candidate: String
		if lower == "localhost" || lower.hasPrefix("localhost:") || lower.hasPrefix("localhost/") {
			candidate = "http://" + trimmed
		} else {
			candidate = "https://" + trimmed
		}
		guard let components = URLComponents(string: candidate),
		      let host = components.host,
		      isValidHost(host) else {
			return nil
		}
		return candidate
	}

	static func canSave(url: String) -> Bool {
		validatedURL(url) != nil
	}

	private var trimmedURL: String {
		Self.normalizedURL(draftURL)
	}

	private var resolvedURL: String? {
		Self.validatedURL(draftURL)
	}

	private var canSubmit: Bool {
		resolvedURL != nil
	}

	private var showsInvalidURLHint: Bool {
		!trimmedURL.isEmpty && !canSubmit
	}

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: 440, onBackdropCancel: onCancel) {
			pinnedIconBadge
				.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 8) {
				Text("Edit Pinned URL")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text("This is what opens first when you click this tab or its favicon.")
					.font(.system(size: 13, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(3)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 0) {
				ArcModalTextField(
					text: $draftURL,
					placeholder: "https://example.com",
					isDark: isDark,
					textColor: isDark ? NSColor(white: 0.96, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0),
					placeholderColor: isDark ? NSColor(white: 1.0, alpha: 0.36) : NSColor(white: 0.0, alpha: 0.36),
					fontSize: 14,
					selectAllOnFocus: true,
					accessibilityIdentifier: "editPinnedURLField",
					accessibilityLabel: "Pinned URL",
					onSubmit: { submitIfValid() },
					onCancel: onCancel
				)
				.frame(height: 24)
			}
			.padding(.horizontal, 14)
			.frame(height: 44)
			.background(
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.strokeBorder(
						showsInvalidURLHint
							? Color.red.opacity(0.75)
							: ArcModalPalette.inputBoxBorder(isDark: isDark),
						lineWidth: 1
					)
			)

			if showsInvalidURLHint {
				Text("Enter a valid URL (for example, https://example.com).")
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(Color.red.opacity(0.92))
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "editPinnedURLCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Save",
					role: .primary,
					keycap: .returnKey,
					isEnabled: canSubmit,
					accessibilityID: "editPinnedURLSaveButton",
					action: { submitIfValid() }
				)
			}
			.padding(.top, 4)
		}
	}

	@ViewBuilder
	private var pinnedIconBadge: some View {
		if let customIcon = iconName?.trimmingCharacters(in: .whitespacesAndNewlines), !customIcon.isEmpty {
			SidebarSpaceIconView(
				iconName: customIcon,
				size: 32,
				weight: .semibold,
				color: ArcModalPalette.primaryText(isDark: isDark)
			)
			.frame(width: 44, height: 44, alignment: .leading)
		} else if let favicon {
			Image(nsImage: favicon)
				.renderingMode(.original)
				.resizable()
				.interpolation(.high)
				.scaledToFit()
				.frame(width: 44, height: 44)
		} else {
			ZStack {
				RoundedRectangle(cornerRadius: 11, style: .continuous)
					.fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
					.frame(width: 44, height: 44)
				Image(systemName: "globe")
					.font(.system(size: 22, weight: .medium))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark).opacity(0.86))
			}
		}
	}

	private func submitIfValid() {
		guard let resolvedURL else { return }
		onSave(resolvedURL)
	}
}
