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
		SidebarAppearance.adaptiveColors(for: model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var tintNSColor: NSColor {
		SidebarAppearance.color(fromHex: node.colorTintHex) ?? colors.tabIcon
	}

	private var isDropIntoTarget: Bool {
		model.dropTarget == .intoFolder(node.id)
	}

	var body: some View {
		HStack(spacing: 8) {
			Button {
				model.toggleFolderCollapsed(node.id)
			} label: {
				Image(systemName: "chevron.right")
					.font(.system(size: 10.5, weight: .semibold))
					.foregroundColor(Color(nsColor: colors.mutedText))
					.rotationEffect(.degrees(node.isCollapsed ? 0 : 90))
					.frame(width: 14, height: 14)
					.contentShape(Rectangle())
			}
			.buttonStyle(PlainButtonStyle())
			.focusable(false)
			.accessibilityLabel(Text(node.isCollapsed ? "Expand Folder" : "Collapse Folder"))

			Image(systemName: node.iconName ?? "folder")
				.font(.system(size: 13.5, weight: .medium))
				.foregroundColor(Color(nsColor: tintNSColor))
				.frame(width: 16, height: 14)

			if isRenaming {
				TextField("Folder Name", text: $draftTitle)
					.textFieldStyle(.plain)
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(Color(nsColor: colors.text))
					.focused($renameFocused)
					.onSubmit { commitRename() }
					.onExitCommand { cancelRename() }
			} else {
				Text(node.title.isEmpty ? "Folder" : node.title)
					.font(.system(size: 13.5, weight: .medium))
					.foregroundColor(Color(nsColor: colors.text))
					.lineLimit(1)
					.truncationMode(.tail)
			}

			Spacer(minLength: 0)

			if hovered && !isRenaming {
				SidebarIconButton(
					symbol: "ellipsis",
					label: "Folder Options",
					foreground: colors.secondaryText,
					hoverFill: colors.closeHover,
					symbolSize: 12
				) {
					draftIcon = node.iconName ?? "folder"
					draftColorHex = node.colorTintHex
					showingAppearance = true
				}
			}
		}
		.padding(.leading, 8 + CGFloat(node.depth) * SidebarAppearance.folderIndentWidth)
		.padding(.trailing, 8)
		.frame(height: SidebarAppearance.rowHeight)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.fill(Color(nsColor: isDropIntoTarget ? colors.selected : (hovered ? colors.hover : .clear)))
		)
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius)
				.strokeBorder(isDropIntoTarget ? Color.accentColor : Color.clear, lineWidth: isDropIntoTarget ? 1.5 : 0)
		)
		.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		.onTapGesture(count: 2) {
			beginRename()
		}
		.onTapGesture {
			model.toggleFolderCollapsed(node.id)
		}
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: node.isCollapsed)
		.onDrag { model.beginDrag(node.id) }
		.modifier(SidebarDragLifecycle(model: model))
		.onDrop(of: [SidebarViewModel.dragType],
		        delegate: SidebarFolderDropDelegate(model: model, nodeID: node.id))
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .before(node.id))
				.offset(y: -(SidebarAppearance.rowSpacing + 6) / 2),
			alignment: .top
		)
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .after(node.id))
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
			Button("New Subfolder") {
				model.createFolder(title: "New Folder", parentFolderID: node.id)
			}
			Button("Rename…") { beginRename() }
			Button("Customize Icon & Color…") {
				draftIcon = node.iconName ?? "folder"
				draftColorHex = node.colorTintHex
				showingAppearance = true
			}
			Divider()
			Button("Delete Folder", role: .destructive) {
				model.deleteFolder(node.id)
			}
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

	func dropExited(info: DropInfo) { model.dropTarget = nil }

	func performDrop(info: DropInfo) -> Bool {
		let fraction = min(1, max(0, info.location.y / SidebarAppearance.rowHeight))
		let target = model.target(for: nodeID, verticalFraction: fraction)
		return model.acceptDrop(providers: info.itemProviders(for: [SidebarViewModel.dragType]), target: target)
	}

	private func updateTarget(_ info: DropInfo) {
		let fraction = min(1, max(0, info.location.y / SidebarAppearance.rowHeight))
		model.dropTarget = model.target(for: nodeID, verticalFraction: fraction)
	}
}
