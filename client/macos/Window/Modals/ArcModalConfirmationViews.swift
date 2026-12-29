import SwiftUI

// MARK: - Quit RiArc Confirmation Modal

struct QuitConfirmationModalView: View {
	static let cardWidth: CGFloat = 484

	var activeDownloadCount: Int = 0
	let onQuitDontAskAgain: () -> Void
	let onCancel: () -> Void
	let onQuit: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: Self.cardWidth, onBackdropCancel: onCancel) {
			ArcModalAppIconBadge()
				.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 6) {
				Text("Quit RiArc?")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				if activeDownloadCount > 0 {
					Text(
						activeDownloadCount == 1
							? "1 active download will be cancelled."
							: "\(activeDownloadCount) active downloads will be cancelled."
					)
					.font(.system(size: 13))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.fixedSize(horizontal: false, vertical: true)
				}
			}

			HStack(spacing: 8) {
				if activeDownloadCount == 0 {
					ArcModalButton(
						title: "Quit, and don't ask again",
						role: .secondary,
						accessibilityID: "quitModalDontAskAgainButton",
						action: onQuitDontAskAgain
					)
				}

				Spacer(minLength: 4)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "quitModalCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Quit",
					role: .primary,
					keycap: .returnKey,
					accessibilityID: "quitModalConfirmButton",
					action: onQuit
				)
			}
			.padding(.top, 8)
		}
	}
}

// MARK: - Delete Folder Confirmation Modal

struct DeleteFolderModalView: View {
	let onDelete: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: ArcModalPalette.defaultCardWidth, onBackdropCancel: onCancel) {
			ArcModalAppIconBadge()
				.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 8) {
				Text("Delete this folder?")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text("Tabs inside will be archived.")
					.font(.system(size: 13, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(2.5)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "deleteFolderModalCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Delete Folder",
					role: .destructive,
					keycap: .returnKey,
					accessibilityID: "deleteFolderModalConfirmButton",
					action: onDelete
				)
			}
			.padding(.top, 6)
		}
	}
}

// MARK: - Delete Space Confirmation Modal

struct DeleteSpaceModalView: View {
	let spaceName: String
	let iconName: String
	let theme: SpaceTheme
	let onDelete: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: ArcModalPalette.defaultCardWidth, onBackdropCancel: onCancel) {
			ArcModalAppIconBadge()
				.padding(.bottom, 4)

			VStack(alignment: .leading, spacing: 9) {
				Text("Delete your \u{201C}\(spaceName)\u{201D} Space?")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text("This will archive all the tabs and folders inside it.")
					.font(.system(size: 13, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(2.5)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "deleteSpaceModalCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Delete",
					role: .destructive,
					keycap: .returnKey,
					accessibilityID: "deleteSpaceModalConfirmButton",
					action: onDelete
				)
			}
			.padding(.top, 12)
		}
	}
}

// MARK: - Clear Archive Confirmation Modal

struct ClearArchivesModalView: View {
	let onConfirm: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: ArcModalPalette.defaultCardWidth, onBackdropCancel: onCancel) {
			ArcModalAppIconBadge()
				.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 8) {
				Text("Are you sure you'd like to Clear Archive?")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text("This action is permanent.")
					.font(.system(size: 13, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(2.5)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "clearArchivesModalCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Clear Archive",
					role: .destructive,
					keycap: .returnKey,
					accessibilityID: "clearArchivesModalConfirmButton",
					action: onConfirm
				)
			}
			.padding(.top, 6)
		}
	}
}

// MARK: - Clear History Confirmation Modal

struct ClearHistoryModalView: View {
	var profileName: String? = nil
	let onConfirm: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	private var detailText: String {
		if let profileName = profileName?.trimmingCharacters(in: .whitespacesAndNewlines), !profileName.isEmpty {
			return "This action is permanent for \u{201C}\(profileName)\u{201D}."
		}
		return "This action is permanent."
	}

	var body: some View {
		ArcModalCard(width: ArcModalPalette.defaultCardWidth, onBackdropCancel: onCancel) {
			ArcModalAppIconBadge()
				.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 8) {
				Text("Are you sure you'd like to Clear History?")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text(detailText)
					.font(.system(size: 13, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(2.5)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "clearHistoryModalCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Clear History",
					role: .destructive,
					keycap: .returnKey,
					accessibilityID: "clearHistoryModalConfirmButton",
					action: onConfirm
				)
			}
			.padding(.top, 6)
		}
	}
}

// MARK: - Delete Profile Confirmation Modal

struct DeleteProfileModalView: View {
	let profileName: String
	let onDelete: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: ArcModalPalette.defaultCardWidth, onBackdropCancel: onCancel) {
			ArcModalAppIconBadge()
				.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 8) {
				Text("Delete your \u{201C}\(profileName)\u{201D} Profile?")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text("This action is permanent.")
					.font(.system(size: 13, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(2.5)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "deleteProfileModalCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Delete",
					role: .destructive,
					keycap: .returnKey,
					accessibilityID: "deleteProfileModalConfirmButton",
					action: onDelete
				)
			}
			.padding(.top, 6)
		}
	}
}
