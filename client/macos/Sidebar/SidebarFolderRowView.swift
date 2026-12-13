import AppKit
import SwiftUI

struct SidebarFolderRowView: View {
	let node: SidebarTreeNode
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var hovered = false
	@State private var isRenaming = false
	@State private var draftTitle = ""
	@State private var showingAppearance = false
	@State private var draftIcon = "folder"
	@State private var draftColorHex: String?
	@FocusState private var renameFocused: Bool

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.previewedTheme ?? model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var customTintColor: NSColor? {
		SidebarAppearance.color(fromHex: node.colorTintHex)
	}

	private var tintNSColor: NSColor {
		customTintColor ?? colors.tabIcon
	}

	private var isDropIntoTarget: Bool {
		model.dropTarget == .intoFolder(node.id)
	}

	private var isPreviewingThisFolder: Bool {
		model.hoveredFolderPreview?.folderID == node.id
	}

	private var isPinnedFolder: Bool {
		node.section == .pinned
	}

	private var displayTitle: String {
		node.title.isEmpty ? "Folder" : node.title
	}

	var body: some View {
		HStack(spacing: 9) {
			if let customIcon = node.iconName, !customIcon.isEmpty, customIcon != "folder" {
				SidebarSpaceIconView(
					iconName: customIcon,
					size: 14,
					weight: .regular,
					color: Color(nsColor: tintNSColor)
				)
				.frame(width: 17, height: 16)
			} else {
				ArcFolderIconView(
					isOpen: !node.isCollapsed,
					colors: colors,
					tintColor: customTintColor
				)
			}

			if isRenaming {
				TextField("Folder Name", text: $draftTitle)
					.textFieldStyle(.plain)
					.font(.system(size: 13, weight: .medium))
					.foregroundColor(Color(nsColor: colors.text))
					.focused($renameFocused)
					.onSubmit { commitRename() }
					.onExitCommand { cancelRename() }
					.onValueChange(of: renameFocused) { isNowFocused in
						if !isNowFocused && isRenaming {
							commitRename()
						}
					}
			} else {
				Text(displayTitle)
					.font(.system(size: 13, weight: .medium))
					.foregroundColor(Color(nsColor: colors.text))
					.lineLimit(1)
					.truncationMode(.tail)
			}

			Spacer(minLength: 0)
		}
		.accessibilityLabel(Text("\(displayTitle), \(node.isCollapsed ? "collapsed" : "expanded")"))
		.padding(.leading, 10 + CGFloat(node.depth) * SidebarAppearance.folderIndentWidth)
		.padding(.trailing, 8)
		.frame(height: SidebarAppearance.rowHeight)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.fill(
					isDropIntoTarget
						? (colors.isDark ? Color.white.opacity(0.26) : Color.black.opacity(0.14))
						: Color(nsColor: (hovered || isPreviewingThisFolder) ? colors.hover : .clear)
				)
		)
		.background(
			GeometryReader { proxy in
				Color.clear.preference(
					key: FolderRowFramePreferenceKey.self,
					value: [node.id: proxy.frame(in: .named("sidebar-root"))]
				)
			}
		)
		.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		.onTapGesture {
			if !isRenaming {
				model.dismissFolderPreview()
				model.toggleFolderCollapsed(node.id)
			}
		}
		.onHover { inside in
			hovered = inside
			if !isRenaming && !showingAppearance {
				model.folderRowHoverChanged(
					folderID: node.id,
					isCollapsed: node.isCollapsed,
					hovered: inside
				)
			}
		}
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered || isPreviewingThisFolder || isDropIntoTarget)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: node.isCollapsed)
		.onDrag {
			model.dismissFolderPreview()
			return model.beginDrag(node.id)
		}
		.modifier(SidebarDragLifecycle(model: model))
		.onDrop(of: [SidebarViewModel.dragType],
		        delegate: SidebarFolderDropDelegate(model: model, nodeID: node.id))
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .before(node.id), colors: colors)
				.offset(y: -(SidebarAppearance.rowSpacing + 6) / 2),
			alignment: .top
		)
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .after(node.id), colors: colors)
				.offset(y: (SidebarAppearance.rowSpacing + 6) / 2),
			alignment: .bottom
		)
		.popover(isPresented: $showingAppearance, arrowEdge: .trailing) {
			SidebarFolderAppearancePopover(
				iconName: $draftIcon,
				colorTintHex: $draftColorHex,
				onApply: { icon, hex in
					model.updateFolderAppearance(node.id, title: nil, iconName: icon, colorTintHex: hex)
				}
			)
		}
		.contextMenu {
			if isPinnedFolder {
				Button("New Nested Folder…") {
					model.createNestedFolderAndRename(parentFolderID: node.id)
				}
				Button("Turn “\(displayTitle)” into Space") {
					model.turnFolderIntoSpace(node.id)
				}
			}
			Button("Copy All Links") {
				model.copyFolderLinks(node.id)
			}
			.disabled(!model.folderHasLinks(node.id))
			Divider()
			Button("Change Icon…") {
				model.dismissFolderPreview()
				draftIcon = node.iconName ?? "folder"
				draftColorHex = node.colorTintHex
				showingAppearance = true
			}
			Button("Rename…") {
				model.dismissFolderPreview()
				beginRename()
			}
			if isPinnedFolder {
				Divider()
				Button("Duplicate") {
					model.duplicateItem(node.id)
				}
				Menu("Move to") {
					let targetFolders = model.availableMoveTargetFolders(excluding: node.id, isFolder: true)
					let otherSpaces = model.sameProfileOtherSpaces()
					if model.isItemNestedInFolder(node.id) {
						Button("Top Level") {
							if let spaceID = model.snapshot.activeSpaceID {
								model.moveItem(node.id, toSpace: spaceID, section: .pinned, parentFolderID: nil)
							}
						}
					}
					if !targetFolders.isEmpty {
						if model.isItemNestedInFolder(node.id) {
							Divider()
						}
						ForEach(targetFolders) { folder in
							Button(folder.title.isEmpty ? "Folder" : folder.title) {
								if let spaceID = model.snapshot.activeSpaceID {
									model.moveItem(node.id, toSpace: spaceID, section: .pinned, parentFolderID: folder.id)
								}
							}
						}
					}
					if !otherSpaces.isEmpty {
						if model.isItemNestedInFolder(node.id) || !targetFolders.isEmpty {
							Divider()
						}
						ForEach(otherSpaces) { space in
							Button {
								model.moveItem(node.id, toSpace: space.id, section: .pinned, parentFolderID: nil)
							} label: {
								Label {
									Text(space.name)
								} icon: {
									Image(nsImage: SidebarSpaceMenuIconImage.image(for: space))
								}
							}
						}
					}
				}
				.disabled(
					!model.isItemNestedInFolder(node.id)
						&& model.availableMoveTargetFolders(excluding: node.id, isFolder: true).isEmpty
						&& model.sameProfileOtherSpaces().isEmpty
				)
			}
			Divider()
			Button("Delete", role: .destructive) {
				model.dismissFolderPreview()
				model.deleteFolder(node.id)
			}
		}
		.onAppear {
			if model.pendingRenameItemID == node.id {
				model.pendingRenameItemID = nil
				beginRename()
			}
		}
		.onValueChange(of: model.pendingRenameItemID) { pendingID in
			if pendingID == node.id {
				model.pendingRenameItemID = nil
				beginRename()
			}
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingAppearance = false
		}
	}

	private func beginRename() {
		draftTitle = node.title
		isRenaming = true
		DispatchQueue.main.async {
			renameFocused = true
		}
	}

	private func commitRename() {
		isRenaming = false
		let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed != node.title else { return }
		model.renameItem(node.id, customTitle: trimmed)
	}

	private func cancelRename() {
		isRenaming = false
	}
}

private struct SidebarFolderAppearancePopover: View {
	@Binding var iconName: String
	@Binding var colorTintHex: String?
	let onApply: (String?, String?) -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			Text("Folder Appearance")
				.font(.system(size: 12, weight: .semibold))

			LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 6), spacing: 6) {
				ForEach(SidebarAppearance.folderIconPresets, id: \.self) { symbol in
					Button {
						iconName = symbol
						onApply(symbol, colorTintHex)
					} label: {
						Image(systemName: symbol)
							.font(.system(size: 13))
							.frame(width: 26, height: 26)
							.background(
								RoundedRectangle(cornerRadius: 6)
									.fill(iconName == symbol ? Color.accentColor.opacity(0.2) : Color.clear)
							)
					}
					.buttonStyle(PlainButtonStyle())
				}
			}

			HStack(spacing: 8) {
				ForEach(Array(SidebarAppearance.folderColorHexPresets.enumerated()), id: \.offset) { _, hex in
					Button {
						colorTintHex = hex
						onApply(iconName, hex)
					} label: {
						ZStack {
							Circle()
								.fill(hex.flatMap { SidebarAppearance.color(fromHex: $0) }.map { Color(nsColor: $0) }
									?? Color.secondary.opacity(0.4))
								.frame(width: 18, height: 18)
							if colorTintHex == hex {
								Circle()
									.strokeBorder(Color.primary, lineWidth: 2)
									.frame(width: 22, height: 22)
							}
						}
					}
					.buttonStyle(PlainButtonStyle())
				}
			}
		}
		.padding(12)
	}
}

private struct SidebarFolderDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let nodeID: UUID

	func validateDrop(info: DropInfo) -> Bool {
		model.hasActiveDrag || info.hasItemsConforming(to: [SidebarViewModel.dragType])
	}

	func dropEntered(info: DropInfo) { updateTarget(info) }

	func dropUpdated(info: DropInfo) -> DropProposal? {
		updateTarget(info)
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		model.clearDropTargetIfMatches { target in
			switch target {
			case .before(nodeID), .after(nodeID), .intoFolder(nodeID):
				return true
			default:
				return false
			}
		}
	}

	func performDrop(info: DropInfo) -> Bool {
		let fraction = min(1, max(0, info.location.y / SidebarAppearance.rowHeight))
		let target = model.target(for: nodeID, verticalFraction: fraction)
		return model.acceptDrop(providers: info.itemProviders(for: [SidebarViewModel.dragType]), target: target)
	}

	private func updateTarget(_ info: DropInfo) {
		let fraction = min(1, max(0, info.location.y / SidebarAppearance.rowHeight))
		model.setDropTarget(model.target(for: nodeID, verticalFraction: fraction))
	}
}
