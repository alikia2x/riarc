import AppKit
import SwiftUI

struct SidebarSpaceSwitcherView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var showingCreateSpace = false
	@State private var showingHistory = false
	@State private var showingArchives = false
	@State private var showingDownloads = false
	@State private var renamingSpace: SidebarSpaceItem?
	@State private var renameDraft = ""

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.snapshot.activeTheme, systemColorScheme: colorScheme)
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
			SidebarIconButton(
				symbol: "clock.arrow.circlepath",
				label: "History",
				foreground: colors.toolbarIcon,
				hoverFill: colors.hover,
				symbolSize: 13
			) {
				showingHistory = true
			}
			.popover(isPresented: $showingHistory, arrowEdge: .top) {
				SidebarHistoryView(model: model, isPresented: $showingHistory)
					.id(model.snapshot.activeProfile?.id)
			}

			SidebarIconButton(
				symbol: "archivebox",
				label: "Recent Archives",
				foreground: colors.toolbarIcon,
				hoverFill: colors.hover,
				symbolSize: 13
			) {
				showingArchives = true
			}
			.popover(isPresented: $showingArchives, arrowEdge: .top) {
				SidebarRecentArchivesView(model: model, isPresented: $showingArchives)
					.id(model.snapshot.activeProfile?.id)
			}

			ZStack {
				SidebarIconButton(
					symbol: "arrow.down.circle",
					label: "Downloads",
					foreground: colors.toolbarIcon,
					hoverFill: colors.hover,
					symbolSize: 13
				) {
					showingDownloads = true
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
			.popover(isPresented: $showingDownloads, arrowEdge: .top) {
				SidebarFullDownloadsView(model: model, isPresented: $showingDownloads)
					.id(model.snapshot.activeProfile?.id)
			}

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
				.padding(.vertical, 2)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			SidebarIconButton(
				symbol: "plus",
				label: "New Space",
				foreground: colors.toolbarIcon,
				hoverFill: colors.hover,
				symbolSize: 13
			) {
				showingCreateSpace = true
			}
			.popover(isPresented: $showingCreateSpace, arrowEdge: .top) {
				CreateSpacePopover(model: model, isPresented: $showingCreateSpace)
			}
		}
		.padding(.horizontal, 10)
		.padding(.top, 6)
		.padding(.bottom, 6)
		.frame(height: 38)
		.overlay(
			Rectangle()
				.fill(Color(nsColor: colors.border))
				.frame(height: 0.5),
			alignment: .top
		)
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
		}
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: model.snapshot.activeSpaceID)
		.onChange(of: model.snapshot.historyPresentationToken) { _, token in
			if token > 0 {
				showingHistory = true
			}
		}
		.onChange(of: model.snapshot.downloadsPresentationToken) { _, token in
			if token > 0 {
				showingDownloads.toggle()
			}
		}
	}

	private func commitSpaceRename(_ space: SidebarSpaceItem) {
		let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
		renamingSpace = nil
		guard !trimmed.isEmpty, trimmed != space.name else { return }
		model.renameSpace(space.id, name: trimmed)
	}
}

private struct SidebarSpaceButton: View {
	let space: SidebarSpaceItem
	@ObservedObject var model: SidebarViewModel
	let colors: BrowserColors
	let onBeginRename: () -> Void

	@State private var hovered = false

	var body: some View {
		Button {
			model.selectSpace(space.id)
		} label: {
			HStack(spacing: 5) {
				Image(systemName: space.iconName)
					.font(.system(size: 12.5, weight: space.isActive ? .semibold : .regular))
				if space.isActive {
					Text(space.name)
						.font(.system(size: 11.5, weight: .medium))
						.lineLimit(1)
						.truncationMode(.tail)
				}
			}
			.foregroundColor(Color(nsColor: space.isActive ? colors.text : colors.secondaryText))
			.padding(.horizontal, space.isActive ? 9 : 7)
			.frame(height: 26)
			.background(
				RoundedRectangle(cornerRadius: 8)
					.fill(Color(nsColor: space.isActive ? colors.selected : (hovered ? colors.hover : .clear)))
			)
			.contentShape(RoundedRectangle(cornerRadius: 8))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.onHover { hovered = $0 }
		.help("\(space.name) (\(space.profileName))")
		.accessibilityLabel(Text("\(space.name), \(space.profileName)"))
		.accessibilityAddTraits(space.isActive ? .isSelected : [])
		.contextMenu {
			Button("Rename…") { onBeginRename() }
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
	}
}

private struct CreateSpacePopover: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool

	@State private var name = ""
	@State private var selectedIcon = "sparkles"
	@State private var selectedThemeIndex = 0
	@State private var selectedProfileID: UUID?
	@State private var createNewProfile = false
	@State private var newProfileName = ""

	private var canSubmit: Bool {
		let spaceValid = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		if createNewProfile {
			return spaceValid && !newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		}
		return spaceValid && (selectedProfileID != nil || model.snapshot.profiles.first != nil)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("New Space")
				.font(.system(size: 13, weight: .semibold))

			TextField("Space Name", text: $name)
				.textFieldStyle(.roundedBorder)
				.onSubmit { submitIfValid() }

			VStack(alignment: .leading, spacing: 6) {
				Text("Icon")
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(.secondary)
				LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 6), spacing: 6) {
					ForEach(SidebarAppearance.spaceIconPresets, id: \.self) { symbol in
						Button {
							selectedIcon = symbol
						} label: {
							Image(systemName: symbol)
								.font(.system(size: 13))
								.frame(width: 26, height: 26)
								.background(
									RoundedRectangle(cornerRadius: 6)
										.fill(selectedIcon == symbol ? Color.accentColor.opacity(0.22) : Color.clear)
								)
						}
						.buttonStyle(PlainButtonStyle())
					}
				}
			}

			VStack(alignment: .leading, spacing: 6) {
				Text("Theme")
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(.secondary)
				HStack(spacing: 8) {
					ForEach(Array(SidebarAppearance.spaceThemePresets.enumerated()), id: \.offset) { index, preset in
						Button {
							selectedThemeIndex = index
						} label: {
							ZStack {
								Circle()
									.fill(SidebarAppearance.swatchColor(for: preset.theme))
									.frame(width: 20, height: 20)
								if selectedThemeIndex == index {
									Circle()
										.strokeBorder(Color.primary, lineWidth: 2)
										.frame(width: 24, height: 24)
								}
							}
						}
						.buttonStyle(PlainButtonStyle())
						.help(preset.name)
					}
				}
			}

			VStack(alignment: .leading, spacing: 6) {
				Toggle("Create New Profile", isOn: $createNewProfile)
					.font(.system(size: 11.5))

				if createNewProfile {
					TextField("Profile Name", text: $newProfileName)
						.textFieldStyle(.roundedBorder)
				} else if !model.snapshot.profiles.isEmpty {
					Picker("Profile", selection: Binding(
						get: { selectedProfileID ?? model.snapshot.activeProfile?.id ?? model.snapshot.profiles[0].id },
						set: { selectedProfileID = $0 }
					)) {
						ForEach(model.snapshot.profiles) { profile in
							Text(profile.name).tag(profile.id)
						}
					}
					.labelsHidden()
				}
			}

			HStack {
				Spacer()
				Button("Cancel") { isPresented = false }
				Button("Create") { submitIfValid() }
					.disabled(!canSubmit)
					.keyboardShortcut(.defaultAction)
			}
		}
		.padding(14)
		.frame(width: 246)
		.onAppear {
			selectedProfileID = model.snapshot.activeProfile?.id ?? model.snapshot.profiles.first?.id
		}
	}

	private func submitIfValid() {
		guard canSubmit else { return }
		let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
		let theme = SidebarAppearance.spaceThemePresets[selectedThemeIndex].theme
		let chosenProfileID = createNewProfile ? nil : (selectedProfileID ?? model.snapshot.profiles.first?.id)
		let trimmedProfileName = createNewProfile ? newProfileName.trimmingCharacters(in: .whitespacesAndNewlines) : nil
		isPresented = false
		model.createSpace(
			name: trimmedName,
			iconName: selectedIcon,
			theme: theme,
			profileID: chosenProfileID,
			newProfileName: trimmedProfileName
		)
	}
}
