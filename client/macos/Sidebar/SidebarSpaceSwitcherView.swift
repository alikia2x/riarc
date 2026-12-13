import AppKit
import SwiftUI

struct SidebarSpaceSwitcherView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var showingPlusPopover = false
	@State private var renamingSpace: SidebarSpaceItem?
	@State private var renameDraft = ""

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	static func activeDownloadProgress(for downloads: [DownloadRecord]) -> Double? {
		let knownSizedActive = downloads.filter { $0.state == .inProgress && $0.totalBytes > 0 }
		guard !knownSizedActive.isEmpty else { return nil }
		let total = knownSizedActive.reduce(0.0) { $0 + Double($1.totalBytes) }
		guard total > 0 else { return nil }
		let received = knownSizedActive.reduce(0.0) { $0 + Double(max(0, $1.receivedBytes)) }
		return min(1.0, max(0.0, received / total))
	}

	private var activeDownloadProgress: Double? {
		Self.activeDownloadProgress(for: model.snapshot.downloads)
	}

	var body: some View {
		HStack(spacing: 6) {
			if !model.isCreatingSpace {
				ZStack {
					SidebarIconButton(
						symbol: "archivebox",
						label: "Library",
						foreground: colors.toolbarIcon,
						hoverFill: colors.hover,
						symbolSize: 13
					) {
						model.isLibraryPresented.toggle()
					}

					if model.snapshot.hasActiveDownloads {
						if let progress = activeDownloadProgress {
							Circle()
								.trim(from: 0, to: max(0.08, progress))
								.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
								.frame(width: 18, height: 18)
								.rotationEffect(.degrees(-90))
								.allowsHitTesting(false)
						} else {
							Circle()
								.fill(Color.accentColor)
								.frame(width: 5, height: 5)
								.offset(x: 6, y: -6)
								.allowsHitTesting(false)
						}
					}
				}
				.popover(isPresented: $model.isLibraryPresented, arrowEdge: .top) {
					SidebarLibraryView(model: model, isPresented: $model.isLibraryPresented)
						.id(model.snapshot.activeProfile?.id)
						.sidebarPopoverAppearance(for: activeTheme)
				}
			}

			GeometryReader { proxy in
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 4) {
						ForEach(model.snapshot.spaces) { space in
							SidebarSpaceButton(
								space: space,
								model: model,
								colors: colors,
								onBeginRename: {
									renameDraft = space.name
									renamingSpace = space
								}
							)
						}
					}
					.padding(.vertical, 1)
					.frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .center)
				}
			}
			.frame(height: 26)
			.frame(maxWidth: .infinity)

			if !model.isCreatingSpace {
				Button {
					showingPlusPopover.toggle()
				} label: {
					Image(systemName: showingPlusPopover ? "xmark" : "plus")
						.font(.system(size: 13, weight: showingPlusPopover ? .semibold : .regular))
						.foregroundColor(Color(nsColor: showingPlusPopover ? colors.text : colors.toolbarIcon))
						.frame(width: 24, height: 24)
						.background(
							RoundedRectangle(cornerRadius: 7)
								.fill(showingPlusPopover ? Color(nsColor: colors.selected) : .clear)
						)
						.contentShape(RoundedRectangle(cornerRadius: 7))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.help("New Space, Folder, or Tab")
				.accessibilityLabel(Text(showingPlusPopover ? "Close Create Menu" : "Create Menu"))
				.popover(isPresented: $showingPlusPopover, arrowEdge: .top) {
					SidebarPlusActionPopover(model: model, isPresented: $showingPlusPopover)
						.sidebarPopoverAppearance(for: activeTheme)
				}
			}
		}
		.padding(.horizontal, 10)
		.padding(.top, 4)
		.padding(.bottom, 6)
		.frame(height: 36)
		.popover(item: $renamingSpace, arrowEdge: .top) { space in
			VStack(alignment: .leading, spacing: 8) {
				Text("Rename Space")
					.font(.system(size: 12, weight: .semibold))
				TextField("Space Name", text: $renameDraft)
					.textFieldStyle(.roundedBorder)
					.frame(width: 190)
					.onSubmit {
						commitSpaceRename(space)
					}
				HStack {
					Spacer()
					Button("Cancel") { renamingSpace = nil }
					Button("Save") { commitSpaceRename(space) }
						.keyboardShortcut(.defaultAction)
				}
			}
			.padding(10)
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: model.snapshot.activeSpaceID)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: showingPlusPopover)
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingPlusPopover = false
			renamingSpace = nil
		}
	}

	private func commitSpaceRename(_ space: SidebarSpaceItem) {
		let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
		renamingSpace = nil
		guard !trimmed.isEmpty, trimmed != space.name else { return }
		model.renameSpace(space.id, name: trimmed)
	}
}

private struct SidebarPlusActionPopover: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			SidebarPlusActionRow(
				title: "New Space",
				symbol: "plus.rectangle.on.folder",
				shortcut: nil
			) {
				isPresented = false
				model.beginCreateSpace()
			}

			SidebarPlusActionRow(
				title: "New Folder",
				symbol: "folder",
				shortcut: nil
			) {
				isPresented = false
				model.createFolder(title: "New Folder", parentFolderID: nil)
			}
			.disabled(model.snapshot.activeSpace == nil)

			Divider()
				.padding(.vertical, 4)
				.padding(.horizontal, 6)

			SidebarPlusActionRow(
				title: "New Split",
				symbol: "rectangle.split.2x1",
				shortcut: "⌃⇧="
			) {
				isPresented = false
				model.perform(.newSplit)
			}
			.disabled(!model.snapshot.canCreateSplit)

			SidebarPlusActionRow(
				title: "New Tab",
				symbol: "plus.square",
				shortcut: "⌘T"
			) {
				isPresented = false
				model.perform(.newTab)
			}
		}
		.padding(8)
		.frame(width: 212)
	}
}

private struct SidebarPlusActionRow: View {
	let title: String
	let symbol: String
	let shortcut: String?
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 10) {
				Image(systemName: symbol)
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(.primary)
					.frame(width: 18)

				Text(title)
					.font(.system(size: 13, weight: .medium))
					.foregroundColor(.primary)

				Spacer(minLength: 8)

				if let shortcut {
					Text(shortcut)
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(.secondary)
				}
			}
			.padding(.horizontal, 10)
			.frame(height: 30)
			.background(
				RoundedRectangle(cornerRadius: 7)
					.fill(hovered ? Color.primary.opacity(0.08) : .clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
	}
}

private struct SidebarSpaceButton: View {
	let space: SidebarSpaceItem
	@ObservedObject var model: SidebarViewModel
	let colors: BrowserColors
	let onBeginRename: () -> Void

	@State private var hovered = false
	@State private var showingIconPicker = false
	@State private var draftIcon = "sparkles"
	@State private var showingThemePicker = false
	@State private var draftTheme: SpaceTheme = .default
	@State private var suppressThemeCommit = false
	@State private var showingNewProfile = false
	@State private var newProfileName = ""

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var hasCustomIcon: Bool {
		!space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	private var isPopoverOpen: Bool {
		showingIconPicker || showingThemePicker || showingNewProfile
	}

	private var activeHighlighted: Bool {
		space.isActive && !model.isCreatingSpace
	}

	var body: some View {
		Button {
			model.selectSpace(space.id)
		} label: {
			Group {
				if hasCustomIcon {
					SidebarSpaceIconView(
						iconName: space.iconName,
						size: 12,
						weight: activeHighlighted ? .semibold : .regular,
						color: Color(
							nsColor: activeHighlighted
								? colors.text
								: (hovered ? colors.text.withAlphaComponent(0.75) : colors.text.withAlphaComponent(0.46))
						)
					)
					.opacity(activeHighlighted ? 1.0 : (hovered ? 0.78 : 0.48))
				} else {
					Circle()
						.fill(
							Color(nsColor: colors.text)
								.opacity(activeHighlighted ? 0.88 : (hovered ? 0.68 : 0.36))
						)
						.frame(width: 5, height: 5)
				}
			}
			.frame(width: 24, height: 24)
			.background(
				RoundedRectangle(cornerRadius: 7)
					.fill(Color(nsColor: isPopoverOpen ? colors.selected : (hovered ? colors.hover : .clear)))
			)
			.contentShape(RoundedRectangle(cornerRadius: 7))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.onHover { hovered = $0 }
		.help("\(space.name) (\(space.profileName))")
		.accessibilityLabel(Text("\(space.name), \(space.profileName)"))
		.accessibilityAddTraits(space.isActive ? .isSelected : [])
		.contextMenu {
			SidebarSpaceMenuContent(
				spaceID: space.id,
				spaceName: space.name,
				currentProfileID: space.profileID,
				profiles: model.snapshot.profiles,
				exportTargetSpaces: model.sameProfileOtherSpaces(for: space.id),
				canDeleteSpace: model.snapshot.spaces.count > 1,
				actions: SidebarSpaceMenuActions(
					onChangeIcon: {
						draftIcon = space.iconName
						showingIconPicker = true
					},
					onRename: onBeginRename,
					onEditTheme: {
						suppressThemeCommit = false
						draftTheme = space.theme
						showingThemePicker = true
					},
					onSelectProfile: { profileID in
						model.reassignSpaceProfile(space.id, to: profileID)
					},
					onNewProfile: {
						newProfileName = ""
						showingNewProfile = true
					},
					onNewFolder: {
						model.createFolder(title: "New Folder", spaceID: space.id, parentFolderID: nil)
					},
					onExportIntoSpace: { targetSpaceID in
						model.exportSpaceIntoFolder(space.id, targetSpaceID: targetSpaceID)
					},
					onDeleteSpace: {
						model.deleteSpace(space.id)
					}
				)
			)
		}
		.popover(isPresented: $showingIconPicker, arrowEdge: .top) {
			SidebarIconPickerPopover(
				selectedIcon: $draftIcon,
				showsReset: !draftIcon.isEmpty,
				theme: activeTheme,
				onSelect: { symbol in
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
				},
				onReset: {
					showingIconPicker = false
					model.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
				}
			)
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.popover(isPresented: $showingThemePicker, arrowEdge: .top) {
			SidebarThemePickerPopover(
				theme: $draftTheme,
				onLiveChange: { updated in
					if space.isActive {
						model.previewTheme(updated)
					}
				},
				onCommit: { finalTheme in
					guard !suppressThemeCommit else {
						suppressThemeCommit = false
						model.previewTheme(nil)
						return
					}
					model.updateSpaceTheme(space.id, theme: finalTheme, iconName: nil)
				}
			)
			.sidebarPopoverAppearance(for: space.isActive ? draftTheme : activeTheme)
		}
		.popover(isPresented: $showingNewProfile, arrowEdge: .top) {
			SidebarNewProfilePopover(
				title: "New Profile",
				profileName: $newProfileName,
				isPresented: $showingNewProfile
			) { createdName in
				model.createProfileAndAssignSpace(space.id, profileName: createdName)
			}
			.sidebarPopoverAppearance(for: activeTheme)
		}
		.onValueChange(of: model.snapshot.activeSpaceID) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				showingThemePicker = false
				model.previewTheme(nil)
			}
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			if showingThemePicker {
				suppressThemeCommit = true
				model.previewTheme(nil)
			}
			showingIconPicker = false
			showingThemePicker = false
			showingNewProfile = false
		}
	}
}
