import AppKit
import SwiftUI

struct SidebarTabListView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		GeometryReader { geometry in
			ScrollView(.vertical) {
				VStack(spacing: SidebarAppearance.rowSpacing) {
					SidebarNewTabRowView(model: model)
					ForEach(model.items, id: \.stableID) { item in
						SidebarTabRowView(item: item, model: model)
							.transition(.opacity.combined(with: .scale(scale: 0.96)))
					}
					Color.clear
						.frame(height: max(40, geometry.size.height - CGFloat(model.items.count + 1) * stride))
						.contentShape(Rectangle())
						.onDrop(of: [SidebarViewModel.dragType], delegate: SidebarTabDropDelegate(model: model, target: nil))
						.overlay(
							SidebarInsertionMarker(visible: model.dropTarget == .end)
								.offset(y: -(SidebarAppearance.rowSpacing + 6) / 2),
							alignment: .top
						)
				}
				.padding(.horizontal, 6)
				.animation(reduceMotion || !model.snapshot.animated ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: model.items.map(\.stableID))
			}
			.focusable(false)
		}
	}

	private var stride: CGFloat { SidebarAppearance.rowHeight + SidebarAppearance.rowSpacing }
}

struct SidebarTabRowView: View {
	let item: SidebarTabItem
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var colors: BrowserColors { BrowserColors(isDark: colorScheme == .dark) }
	private var active: Bool {
		if let activeItemID = model.snapshot.activeItemID {
			return activeItemID == item.itemID
		}
		return model.snapshot.activeHandle != nil && model.snapshot.activeHandle == item.id
	}
	private var fill: NSColor {
		active ? (hovered ? colors.selectedHover : colors.selected) : (hovered ? colors.hover : .clear)
	}

	var body: some View {
		HStack(spacing: 0) {
			HStack(spacing: 11) {
				SidebarFavicon(image: item.favicon, fallback: "globe", tint: colors.tabIcon)
				Text(item.title.isEmpty ? "New Tab" : item.title)
					.font(.system(size: 14))
					.foregroundColor(Color(nsColor: colors.text))
					.lineLimit(1)
					.truncationMode(.tail)
				Spacer(minLength: 0)
			}
			.padding(.leading, 11)
			.padding(.trailing, hovered ? 6 : 12)
			.frame(maxWidth: .infinity)
			.frame(height: SidebarAppearance.rowHeight)
			.contentShape(Rectangle())
			.onTapGesture { model.selectItem(item) }
			.accessibilityAddTraits(active ? .isSelected : [])
			if hovered {
				SidebarIconButton(symbol: "xmark", label: "Close Tab", foreground: colors.closeIcon,
				                  hoverFill: colors.closeHover, symbolSize: 11) { model.closeItem(item) }
					.padding(.trailing, 6)
					.transition(.opacity)
			}
		}
		.frame(height: SidebarAppearance.rowHeight)
		.background(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius).fill(Color(nsColor: fill)))
		.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: active)
		.onDrag { model.beginDrag(item.itemID) }
		.modifier(SidebarDragLifecycle(model: model))
		.onDrop(of: [SidebarViewModel.dragType], delegate: SidebarTabDropDelegate(model: model, target: item.itemID))
		.contextMenu {
			if item.id != 0 {
				Button("Reload Tab") { model.perform(.reload(item.id)) }
				Button("Close Tab") { model.perform(.closeTab(item.id)) }
			} else {
				Button("Close Tab") { model.closeItem(item) }
			}
		}
		.overlay(
			SidebarInsertionMarker(visible: model.dropTarget == .before(item.itemID))
				.offset(y: -(SidebarAppearance.rowSpacing + 6) / 2),
			alignment: .top
		)
	}
}

private struct SidebarNewTabRowView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	private var colors: BrowserColors { BrowserColors(isDark: colorScheme == .dark) }

	var body: some View {
		Button { model.perform(.newTab) } label: {
			HStack(spacing: 11) {
				Image(systemName: "plus").font(.system(size: 14)).frame(width: 14, height: 14)
				Text("New Tab").font(.system(size: 14))
				Spacer(minLength: 0)
			}
			.foregroundColor(Color(nsColor: colors.mutedText))
			.padding(.horizontal, 11)
			.frame(height: SidebarAppearance.rowHeight)
			.frame(maxWidth: .infinity)
			.contentShape(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.background(RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius).fill(hovered ? Color(nsColor: colors.hover) : .clear))
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
	}
}

private struct SidebarInsertionMarker: View {
	let visible: Bool
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		HStack(spacing: 0) {
			Circle().frame(width: 6, height: 6)
			Rectangle().frame(height: 2)
		}
		.foregroundColor(Color.accentColor)
		.padding(.horizontal, 6)
		.frame(height: 6)
		.opacity(visible ? 1 : 0)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private struct SidebarTabDropDelegate: DropDelegate {
	let model: SidebarViewModel
	let target: UUID?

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
		let insertion = model.target(relativeTo: target, lowerHalf: info.location.y > SidebarAppearance.rowHeight / 2)
		return model.acceptDrop(providers: info.itemProviders(for: [SidebarViewModel.dragType]), target: insertion)
	}

	private func updateTarget(_ info: DropInfo) {
		model.dropTarget = model.target(relativeTo: target, lowerHalf: info.location.y > SidebarAppearance.rowHeight / 2)
	}
}
