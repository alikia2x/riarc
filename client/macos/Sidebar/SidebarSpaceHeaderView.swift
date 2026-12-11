import AppKit
import SwiftUI

struct SidebarSpaceHeaderDisplay: Equatable {
	let id: UUID
	let title: String
	let iconName: String
	let theme: SpaceTheme
}

struct SidebarSpaceRenameState: Equatable {
	var isRenaming = false
	var editingSpaceID: UUID?
	var draftName = ""

	mutating func begin(space: SpaceRecord) {
		isRenaming = true
		editingSpaceID = space.id
		draftName = space.name
	}

	mutating func cancel() {
		isRenaming = false
		editingSpaceID = nil
		draftName = ""
	}

	mutating func sync(activeSpace: SpaceRecord?) {
		guard editingSpaceID != activeSpace?.id else { return }
		isRenaming = false
		editingSpaceID = activeSpace?.id
		draftName = activeSpace?.name ?? ""
	}

	mutating func commitName(for space: SpaceRecord) -> String? {
		let targetSpaceID = editingSpaceID
		let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
		cancel()
		guard targetSpaceID == nil || targetSpaceID == space.id else { return nil }
		guard !trimmed.isEmpty, trimmed != space.name else { return nil }
		return trimmed
	}
}

struct SidebarSpaceHeaderView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false
	@State private var renameState = SidebarSpaceRenameState()
	@FocusState private var renameFocused: Bool

	static func display(for snapshot: SidebarSnapshot) -> SidebarSpaceHeaderDisplay? {
		guard let space = snapshot.activeSpace else { return nil }
		return SidebarSpaceHeaderDisplay(
			id: space.id,
			title: space.name,
			iconName: space.iconName,
			theme: space.theme
		)
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private func iconColor(for space: SpaceRecord) -> Color {
		if space.theme.style != .default, let primary = space.theme.colors.first {
			return Color(red: primary.red, green: primary.green, blue: primary.blue)
		}
		return Color(nsColor: colors.secondaryText)
	}

	var body: some View {
		Group {
			if let space = model.snapshot.activeSpace {
				HStack(spacing: 7) {
					Image(systemName: space.iconName)
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundColor(iconColor(for: space))
						.frame(width: 16, height: 16)

					if renameState.isRenaming {
						TextField("Space Name", text: $renameState.draftName)
							.textFieldStyle(.plain)
							.font(.system(size: 13, weight: .semibold))
							.foregroundColor(Color(nsColor: colors.text))
							.focused($renameFocused)
							.id(space.id)
							.onSubmit { commitRename(space) }
							.onExitCommand {
								renameState.cancel()
								renameFocused = false
							}
					} else {
						Text(space.name)
							.font(.system(size: 13, weight: .semibold))
							.foregroundColor(Color(nsColor: colors.text))
							.lineLimit(1)
							.truncationMode(.tail)
					}

					Spacer(minLength: 4)

					if hovered && !renameState.isRenaming {
						Menu {
							spaceMenuItems(space)
						} label: {
							Image(systemName: "ellipsis")
								.font(.system(size: 12, weight: .medium))
								.foregroundColor(Color(nsColor: colors.secondaryText))
								.frame(width: 22, height: 22)
								.background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: colors.hover)))
								.contentShape(RoundedRectangle(cornerRadius: 6))
						}
						.menuStyle(.borderlessButton)
						.menuIndicator(.hidden)
						.fixedSize()
						.focusable(false)
						.help("Space Options")
						.accessibilityLabel(Text("Space Options"))
					}
				}
				.padding(.horizontal, 14)
				.padding(.vertical, 4)
				.frame(height: 28)
				.contentShape(Rectangle())
				.onTapGesture(count: 2) {
					beginRename(space)
				}
				.onHover { hovered = $0 }
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
				.contextMenu {
					spaceMenuItems(space)
				}
			}
		}
		.onChange(of: model.snapshot.activeSpace?.id) { _, _ in
			renameState.sync(activeSpace: model.snapshot.activeSpace)
			renameFocused = false
		}
	}

	@ViewBuilder
	private func spaceMenuItems(_ space: SpaceRecord) -> some View {
		Button("Rename…") {
			beginRename(space)
		}
		Menu("Theme") {
			ForEach(SidebarAppearance.spaceThemePresets, id: \.name) { preset in
				Button {
					model.updateSpaceTheme(space.id, theme: preset.theme, iconName: nil)
				} label: {
					Text(space.theme == preset.theme ? "✓ \(preset.name)" : preset.name)
				}
			}
		}
		Menu("Profile") {
			ForEach(model.snapshot.profiles) { profile in
				Button {
					model.reassignSpaceProfile(space.id, to: profile.id)
				} label: {
					Text(profile.id == space.profileID ? "✓ \(profile.name)" : profile.name)
				}
			}
		}
		Divider()
		Button("Delete Space", role: .destructive) {
			model.deleteSpace(space.id)
		}
		.disabled(model.snapshot.spaces.count <= 1)
	}

	private func beginRename(_ space: SpaceRecord) {
		renameState.begin(space: space)
		DispatchQueue.main.async {
			renameFocused = true
		}
	}

	private func commitRename(_ space: SpaceRecord) {
		guard let newName = renameState.commitName(for: space) else { return }
		model.renameSpace(space.id, name: newName)
	}
}
