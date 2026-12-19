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
	@State private var draftIcon = ""
	@State private var draftColorHex: String?

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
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

	private var isDraggedSource: Bool {
		model.isItemDragged(node.id)
	}

	private var isHiddenForLanding: Bool {
		model.isItemHiddenForDragLanding(node.id)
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
				let allowsFolderAnimation = !reduceMotion
					&& !model.isFrozenSnapshot
					&& !model.isSpaceSlideActive
					&& model.snapshot.animated
				ArcFolderIconView(
					isOpen: !node.isCollapsed,
					colors: colors,
					tintColor: customTintColor
				)
				.animation(
					allowsFolderAnimation ? ArcCollapsibleDrawerLayout.springAnimation() : nil,
					value: node.isCollapsed
				)
			}

			if isRenaming {
				SidebarInlineRenameTextField(
					text: $draftTitle,
					placeholder: "Folder Name",
					font: .systemFont(ofSize: SidebarAppearance.tabTitleFontSize, weight: .regular),
					textColor: colors.tabTitleText,
					selectionFillColor: colors.commandSelectionColor(for: activeTheme),
					selectionTextColor: colors.commandSelectionTextColor(for: activeTheme),
					onCommit: { commitRename() },
					onCancel: { cancelRename() }
				)
				.frame(height: 20)
			} else {
				Text(displayTitle)
					.font(.system(size: SidebarAppearance.tabTitleFontSize, weight: .regular))
					.foregroundColor(Color(nsColor: colors.tabTitleText))
					.lineLimit(1)
					.truncationMode(.tail)
			}

			Spacer(minLength: 0)
		}
		.opacity(isDraggedSource ? 0.30 : 1.0)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: isDraggedSource)
		.accessibilityLabel(Text("\(displayTitle), \(node.isCollapsed ? "collapsed" : "expanded")"))
		.padding(.leading, 10 + CGFloat(node.depth) * SidebarAppearance.folderIndentWidth)
		.padding(.trailing, 8)
		.frame(height: SidebarAppearance.rowHeight)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.fill(
					isDraggedSource
						? (colors.isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
						: (isDropIntoTarget
							? (colors.isDark ? Color.white.opacity(0.26) : Color.black.opacity(0.14))
							: Color(nsColor: (hovered || isPreviewingThisFolder) ? colors.hover : .clear))
				)
				.animation(
					reduceMotion ? nil : .easeInOut(duration: 0.12),
					value: hovered || isPreviewingThisFolder || isDropIntoTarget || isDraggedSource
				)
		)
		.background(
			SidebarMiddleClickTarget(
				itemID: node.id,
				supportsMiddleClick: false,
				isDraggable: !isRenaming,
				isLiveSidebarItem: !model.isFrozenSnapshot
			) {}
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
		.opacity(isHiddenForLanding ? 0 : 1)
		.animation(nil, value: isHiddenForLanding)
		.modifier(SidebarAtomicRowGeometryModifier())
		.popover(isPresented: $showingAppearance, arrowEdge: .trailing) {
			SidebarIconPickerPopover(
				selectedIcon: $draftIcon,
				colorTintHex: $draftColorHex,
				showsReset: !draftIcon.isEmpty,
				theme: activeTheme,
				onSelect: { symbol in
					model.updateFolderAppearance(node.id, title: nil, iconName: symbol, colorTintHex: draftColorHex)
				},
				onReset: {
					model.updateFolderAppearance(node.id, title: nil, iconName: "folder", colorTintHex: draftColorHex)
				},
				onTintChange: { hex in
					model.updateFolderAppearance(
						node.id,
						title: nil,
						iconName: draftIcon.isEmpty ? "folder" : draftIcon,
						colorTintHex: hex
					)
				}
			)
			.sidebarPopoverAppearance(for: activeTheme)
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
				draftIcon = (node.iconName == "folder" ? "" : (node.iconName ?? ""))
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
				let targetModel = model
				DispatchQueue.main.async { [weak targetModel] in
					guard let targetModel, targetModel.pendingRenameItemID == node.id else { return }
					targetModel.pendingRenameItemID = nil
				}
				beginRename()
			}
		}
		.onValueChange(of: model.popoverDismissToken) { _ in
			showingAppearance = false
		}
		.padding(.vertical, SidebarAppearance.rowSpacing / 2)
		.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
		.contentShape(Rectangle())
		.onDrop(
			of: [SidebarViewModel.dragType],
			delegate: SidebarFolderDropDelegate(model: model, nodeID: node.id)
		)
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .before(node.id), colors: colors, theme: activeTheme)
				.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
				.offset(y: -3.25),
			alignment: .top
		)
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .after(node.id), colors: colors, theme: activeTheme)
				.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
				.offset(y: 3.25),
			alignment: .bottom
		)
	}

	private func beginRename() {
		draftTitle = node.title
		isRenaming = true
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
		let halfSpacing = SidebarAppearance.rowSpacing / 2
		let fraction = min(1, max(0, (info.location.y - halfSpacing) / SidebarAppearance.rowHeight))
		let target = model.target(for: nodeID, verticalFraction: fraction)
		return model.acceptInProcessDrop(info: info, target: target)
	}

	private func updateTarget(_ info: DropInfo) {
		let halfSpacing = SidebarAppearance.rowSpacing / 2
		let fraction = min(1, max(0, (info.location.y - halfSpacing) / SidebarAppearance.rowHeight))
		model.setDropTarget(model.target(for: nodeID, verticalFraction: fraction))
	}
}
