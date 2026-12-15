import AppKit
import SwiftUI

typealias CreateProfileModalOverlayHostView = ArcModalOverlayHostView

struct CreateProfileModalView: View {
	let existingProfileNames: [String]
	let onCreate: (String) -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var profileName: String

	init(
		existingProfileNames: [String] = [],
		initialName: String = "",
		onCreate: @escaping (String) -> Void,
		onCancel: @escaping () -> Void
	) {
		self.existingProfileNames = existingProfileNames
		self.onCreate = onCreate
		self.onCancel = onCancel
		self._profileName = State(initialValue: initialName)
	}

	static func normalizedName(_ raw: String) -> String {
		raw.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	static func isDuplicateName(_ raw: String, existingNames: [String]) -> Bool {
		let candidate = normalizedName(raw).lowercased()
		guard !candidate.isEmpty else { return false }
		return existingNames.contains { normalizedName($0).lowercased() == candidate }
	}

	static func canCreate(name: String, existingNames: [String]) -> Bool {
		let trimmed = normalizedName(name)
		guard !trimmed.isEmpty else { return false }
		return !isDuplicateName(trimmed, existingNames: existingNames)
	}

	private var trimmedName: String {
		Self.normalizedName(profileName)
	}

	private var isDuplicate: Bool {
		Self.isDuplicateName(profileName, existingNames: existingProfileNames)
	}

	private var canSubmit: Bool {
		Self.canCreate(name: profileName, existingNames: existingProfileNames)
	}

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: 376, onBackdropCancel: onCancel) {
			ProfileSmileyPlusBadge(isDark: isDark)

			VStack(alignment: .leading, spacing: 7) {
				Text("Create a new Profile")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text("Profiles make your Spaces truly separate \u{2014} with their own history, saved passwords, extensions, and other browsing data. No more flipping between work and personal accounts!")
					.font(.system(size: 12.5, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(2.5)
					.fixedSize(horizontal: false, vertical: true)
			}

			VStack(alignment: .leading, spacing: 8) {
				Text("What do you want to call this Profile?")
					.font(.system(size: 12, weight: .medium))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark).opacity(0.90))

				VStack(spacing: 6) {
					ArcModalTextField(
						text: $profileName,
						placeholder: "Personal",
						isDark: isDark,
						textColor: isDark ? NSColor(white: 0.96, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0),
						placeholderColor: isDark ? NSColor(white: 1.0, alpha: 0.36) : NSColor(white: 0.0, alpha: 0.36),
						fontSize: 13.5,
						selectAllOnFocus: false,
						accessibilityIdentifier: "createProfileNameField",
						accessibilityLabel: "Profile Name",
						onSubmit: { submitIfValid() },
						onCancel: { onCancel() }
					)
					.frame(height: 22)

					Rectangle()
						.fill(isDuplicate ? Color.red.opacity(0.75) : (isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.16)))
						.frame(height: 1)
				}

				if isDuplicate {
					Text("A Profile with this name already exists.")
						.font(.system(size: 11, weight: .medium))
						.foregroundColor(Color.red.opacity(0.92))
						.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
				}

				HStack(spacing: 5) {
					Image(systemName: "info.circle")
						.font(.system(size: 11))
						.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))
					Text("Profiles are not synced between computers.")
						.font(.system(size: 11, weight: .regular))
						.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))
				}
				.padding(.top, 2)
			}
			.animation(ArcMotion.swiftUIQuickSpring(reduceMotion: reduceMotion), value: isDuplicate)

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "createProfileCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Create Profile",
					role: .primary,
					keycap: .returnKey,
					isEnabled: canSubmit,
					accessibilityID: "createProfileConfirmButton",
					action: { submitIfValid() }
				)
			}
			.padding(.top, 6)
		}
	}

	private func submitIfValid() {
		guard canSubmit else { return }
		onCreate(trimmedName)
	}
}

private struct ProfileSmileyPlusBadge: View {
	let isDark: Bool

	var body: some View {
		ZStack(alignment: .bottomTrailing) {
			ZStack {
				Circle()
					.fill(
						LinearGradient(
							colors: isDark
								? [Color(red: 0.22, green: 0.24, blue: 0.56), Color(red: 0.16, green: 0.18, blue: 0.44)]
								: [Color(red: 0.30, green: 0.34, blue: 0.86), Color(red: 0.22, green: 0.26, blue: 0.74)],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
					)
					.frame(width: 38, height: 38)
					.overlay(
						Circle()
							.strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5)
					)

				VStack(spacing: 4) {
					HStack(spacing: 6) {
						Capsule()
							.fill(Color.white.opacity(0.94))
							.frame(width: 2.8, height: 7.5)
						Capsule()
							.fill(Color.white.opacity(0.94))
							.frame(width: 2.8, height: 7.5)
					}
					Path { path in
						path.addArc(
							center: CGPoint(x: 8, y: 0),
							radius: 6.5,
							startAngle: .degrees(20),
							endAngle: .degrees(160),
							clockwise: false
						)
					}
					.stroke(Color.white.opacity(0.94), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
					.frame(width: 16, height: 7)
				}
			}

			ZStack {
				Circle()
					.fill(Color(red: 0.18, green: 0.78, blue: 0.36))
					.frame(width: 15, height: 15)
					.overlay(
						Circle()
							.strokeBorder(isDark ? Color(red: 0.086, green: 0.094, blue: 0.168) : Color.white, lineWidth: 1.5)
					)

				Image(systemName: "plus")
					.font(.system(size: 8.5, weight: .bold))
					.foregroundColor(.white)
			}
			.offset(x: 3, y: 3)
		}
		.frame(width: 41, height: 41, alignment: .topLeading)
		.accessibilityHidden(true)
	}
}

enum CreateProfileModalPresenter {
	@discardableResult
	static func present(
		in window: NSWindow,
		existingProfileNames: [String] = [],
		initialName: String = "",
		onCreate: @escaping (String) -> Void,
		onCancel: (() -> Void)? = nil
	) -> CreateProfileModalOverlayHostView? {
		ArcModalPresenter.present(
			in: window,
			id: .createProfile,
			accessibilityIdentifier: "createProfileModalOverlay",
			focusOverlayImmediately: false,
			onCancel: onCancel
		) { dismissOverlay in
			CreateProfileModalView(
				existingProfileNames: existingProfileNames,
				initialName: initialName,
				onCreate: { createdName in
					dismissOverlay()
					onCreate(createdName)
				},
				onCancel: {
					dismissOverlay()
					onCancel?()
				}
			)
		}
	}

	static func dismiss(in window: NSWindow, animated: Bool = true) {
		if ArcModalPresenter.activeModalID(in: window) == .createProfile {
			ArcModalPresenter.dismiss(in: window, animated: animated)
		}
	}

	static func isPresented(in window: NSWindow) -> Bool {
		ArcModalPresenter.activeModalID(in: window) == .createProfile
	}
}
