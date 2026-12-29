import AppKit
import SwiftUI

struct SidebarFolderRowView: View {
	let node: SidebarTreeNode
	let model: SidebarViewModel
	private let precomputedTheme: SpaceTheme?
	private let precomputedColors: BrowserColors?
	private let precomputedDropTarget: SidebarDropTarget?
	private let precomputedIsDraggedSource: Bool?
	private let precomputedIsHiddenForLanding: Bool?
	private let precomputedIsPreviewing: Bool?
	private let precomputedPendingRename: Bool?
	private let precomputedPopoverDismissToken: Int?
	private let precomputedInsertionStrokeColor: Color?
	private let precomputedHasActiveDrag: Bool?
	private let precomputedAllowsAnimation: Bool?
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var hovered = false
	@State private var isRenaming = false
	@State private var draftTitle = ""
	@State private var showingAppearance = false
	@State private var draftIcon = ""
	@State private var draftColorHex: String?

	init(
		node: SidebarTreeNode,
		model: SidebarViewModel,
		theme: SpaceTheme? = nil,
		colors: BrowserColors? = nil,
		dropTarget: SidebarDropTarget? = nil,
		isDraggedSource: Bool? = nil,
		isHiddenForLanding: Bool? = nil,
		isPreviewing: Bool? = nil,
		isPendingRename: Bool? = nil,
		popoverDismissToken: Int? = nil,
		insertionStrokeColor: Color? = nil,
		hasActiveDrag: Bool? = nil,
		allowsAnimation: Bool? = nil
	) {
		self.node = node
		self.model = model
		self.precomputedTheme = theme
		self.precomputedColors = colors
		self.precomputedDropTarget = dropTarget
		self.precomputedIsDraggedSource = isDraggedSource
		self.precomputedIsHiddenForLanding = isHiddenForLanding
		self.precomputedIsPreviewing = isPreviewing
		self.precomputedPendingRename = isPendingRename
		self.precomputedPopoverDismissToken = popoverDismissToken
		self.precomputedInsertionStrokeColor = insertionStrokeColor
		self.precomputedHasActiveDrag = hasActiveDrag
		self.precomputedAllowsAnimation = allowsAnimation
	}

	private var activeTheme: SpaceTheme {
		precomputedTheme ?? model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		precomputedColors ?? SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var customTintColor: NSColor? {
		SidebarAppearance.color(fromHex: node.colorTintHex)
	}

	private var tintNSColor: NSColor {
		customTintColor ?? colors.tabIcon
	}

	private var resolvedDropTarget: SidebarDropTarget? {
		precomputedDropTarget ?? model.dropTarget
	}

	private var isDropIntoTarget: Bool {
		resolvedDropTarget == .intoFolder(node.id)
	}

	private var isDraggedSource: Bool {
		precomputedIsDraggedSource ?? model.isItemDragged(node.id)
	}

	private var isHiddenForLanding: Bool {
		precomputedIsHiddenForLanding ?? model.isItemHiddenForDragLanding(node.id)
	}

	private var isPreviewingThisFolder: Bool {
		precomputedIsPreviewing ?? (model.hoveredFolderPreview?.folderID == node.id)
	}

	private var allowsRowAnimation: Bool {
		if let precomputedAllowsAnimation {
			return !reduceMotion && precomputedAllowsAnimation
		}
		return !reduceMotion
			&& !model.isFrozenSnapshot
			&& !model.isSpaceSlideActive
	}

	private var pendingRenameMatches: Bool {
		precomputedPendingRename ?? (model.pendingRenameItemID == node.id)
	}

	private var effectivePopoverDismissToken: Int {
		precomputedPopoverDismissToken ?? model.popoverDismissToken
	}

	private var isPinnedFolder: Bool {
		node.section == .pinned
	}

	private var effectiveHasActiveDrag: Bool {
		precomputedHasActiveDrag ?? model.hasActiveDrag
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
					weight: .semibold,
					color: Color(nsColor: tintNSColor)
				)
				.frame(width: 17, height: 16)
			} else {
				let allowsFolderAnimation = allowsRowAnimation && model.snapshot.animated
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
					font: .systemFont(ofSize: SidebarAppearance.tabTitleFontSize, weight: .bold),
					textColor: colors.text,
					selectionFillColor: colors.commandSelectionColor(for: activeTheme),
					selectionTextColor: colors.commandSelectionTextColor(for: activeTheme),
					onCommit: { commitRename() },
					onCancel: { cancelRename() }
				)
				.frame(height: 20)
			} else {
				Text(displayTitle)
					.font(.system(size: SidebarAppearance.tabTitleFontSize, weight: .bold))
					.foregroundColor(Color(nsColor: colors.text))
					.lineLimit(1)
					.truncationMode(.tail)
			}

			Spacer(minLength: 0)
		}
		.opacity(isDraggedSource ? 0.30 : 1.0)
		.animation(allowsRowAnimation ? .easeInOut(duration: 0.12) : nil, value: isDraggedSource)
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
							: Color(nsColor: (!effectiveHasActiveDrag && (hovered || isPreviewingThisFolder)) ? colors.hover : .clear))
				)
				.animation(
					allowsRowAnimation ? .easeInOut(duration: 0.12) : nil,
					value: (!effectiveHasActiveDrag && (hovered || isPreviewingThisFolder)) || isDropIntoTarget || isDraggedSource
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
			if node.isCollapsed && !isRenaming && !showingAppearance {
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
			Button("New Tab") {
				model.newTabInFolder(node.id)
			}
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
			Button("Copy All Links as Markdown") {
				model.copyFolderLinksAsMarkdown(node.id)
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
			if pendingRenameMatches {
				model.pendingRenameItemID = nil
				beginRename()
			}
		}
		.onValueChange(of: pendingRenameMatches) { shouldRename in
			if shouldRename {
				let targetModel = model
				DispatchQueue.main.async { [weak targetModel] in
					guard let targetModel, targetModel.pendingRenameItemID == node.id else { return }
					targetModel.pendingRenameItemID = nil
				}
				beginRename()
			}
		}
		.onValueChange(of: effectivePopoverDismissToken) { _ in
			showingAppearance = false
		}
		.padding(.vertical, SidebarAppearance.rowSpacing / 2)
		.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
		.contentShape(Rectangle())
		.modifier(
			ConditionalSidebarDropModifier(enabled: precomputedHasActiveDrag ?? model.hasActiveDrag) {
				SidebarFolderDropDelegate(model: model, nodeID: node.id)
			}
		)
		.overlay(
			Group {
				if resolvedDropTarget == .before(node.id) {
					SidebarInsertionMarker(
						visible: true,
						colors: colors,
						theme: activeTheme,
						strokeColorOverride: precomputedInsertionStrokeColor
					)
					.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
					.offset(y: -3.25)
				}
			},
			alignment: .top
		)
		.overlay(
			Group {
				if resolvedDropTarget == .after(node.id) {
					SidebarInsertionMarker(
						visible: true,
						colors: colors,
						theme: activeTheme,
						strokeColorOverride: precomputedInsertionStrokeColor
					)
					.padding(.horizontal, SidebarAppearance.outerHorizontalPadding)
					.offset(y: 3.25)
				}
			},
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

	func dropEntered(info: DropInfo) { _ = updateTarget(info) }

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard updateTarget(info) else { return DropProposal(operation: .cancel) }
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

	@discardableResult
	private func updateTarget(_ info: DropInfo) -> Bool {
		let halfSpacing = SidebarAppearance.rowSpacing / 2
		let fraction = min(1, max(0, (info.location.y - halfSpacing) / SidebarAppearance.rowHeight))
		let resolved = model.target(for: nodeID, verticalFraction: fraction)
		model.setDropTarget(resolved)
		return resolved != nil
	}
}
