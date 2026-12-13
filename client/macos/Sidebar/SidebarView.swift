import AppKit
import SwiftUI

struct SidebarView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		Group {
			if model.isLibraryPresented {
				SidebarLibraryView(model: model, isPresented: $model.isLibraryPresented)
			} else {
				ZStack(alignment: .bottomLeading) {
					VStack(spacing: 0) {
						SidebarHeaderView(model: model)
						if model.isCreatingSpace {
							SidebarCreateSpaceView(model: model)
						} else {
							SidebarFavoritesGridView(model: model)
							SidebarSpaceHeaderView(model: model)
							SidebarTabListView(model: model)
								.padding(.top, 2)
						}
						SidebarSpaceSwitcherView(model: model)
					}

					if model.isLibraryHoverStackPresented
						&& !model.isCreatingSpace
						&& !model.snapshot.stackDownloads.isEmpty {
						SidebarDownloadsStackView(model: model)
							.padding(.bottom, 34)
							.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
					}
				}
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: model.isLibraryHoverStackPresented)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.background(Color.clear)
		.ignoresSafeArea(.container)
		.coordinateSpace(name: "sidebar-root")
		.onPreferenceChange(FolderRowFramePreferenceKey.self) { frames in
			model.updateFolderRowFrames(frames)
		}
		.onHover { inside in
			if !inside && !model.hasActiveDrag {
				model.dropTarget = nil
			}
			if !inside {
				model.libraryButtonHoverChanged(false)
				model.libraryHoverStackHoverChanged(false)
			}
		}
	}
}

struct SidebarDragLifecycle: ViewModifier {
	let model: SidebarViewModel

	@ViewBuilder func body(content: Content) -> some View {
		if #available(macOS 26.0, *) {
			content.onDragSessionUpdated { session in
				switch session.phase {
				case .ended(let operation):
					switch operation {
					case .cancel, .forbidden:
						model.endDragSession(cancelled: true)
					default:
						model.endDragSession(cancelled: false)
					}
				default:
					break
				}
			}
		} else {
			content
		}
	}
}

struct SidebarIconButton: View {
	let symbol: String
	let label: String
	let foreground: NSColor
	let hoverFill: NSColor
	var symbolSize: CGFloat = 14
	var enabled = true
	let action: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: symbolSize, weight: .regular))
				.foregroundColor(Color(nsColor: foreground))
				.opacity(enabled ? 1 : 0.35)
				.frame(width: 24, height: 24)
				.contentShape(RoundedRectangle(cornerRadius: 6))
		}
		.buttonStyle(PlainButtonStyle())
		.focusable(false)
		.disabled(!enabled)
		.background(RoundedRectangle(cornerRadius: 6).fill(hovered && enabled ? Color(nsColor: hoverFill) : .clear))
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: hovered)
		.help(label)
		.accessibilityLabel(Text(label))
	}
}

struct SidebarFavicon: View {
	let image: NSImage?
	let fallback: String
	let tint: NSColor

	var body: some View {
		Group {
			if let image {
				Image(nsImage: image)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.clipShape(RoundedRectangle(cornerRadius: 4))
			} else {
				Image(systemName: fallback)
					.font(.system(size: 13.5))
					.foregroundColor(Color(nsColor: tint))
			}
		}
		.frame(width: 16, height: 16)
		.accessibilityHidden(true)
	}
}
