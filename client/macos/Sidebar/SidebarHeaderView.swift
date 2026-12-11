import AppKit
import SwiftUI

struct SidebarHeaderView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var locationHovered = false

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var location: String {
		let url = model.snapshot.locationURL
		return url.isEmpty ? "Search or Enter URL..." : (URL(string: url)?.host ?? url)
	}

	var body: some View {
		VStack(spacing: 16) {
			HStack(spacing: 0) {
				Color.clear.frame(width: 68, height: 24)
				control("sidebar.left", command: .toggleSidebar)
				Spacer(minLength: 4)
				HStack(spacing: 8) {
					control("arrow.left", command: .back(), enabled: model.snapshot.canGoBack)
					control("arrow.right", command: .forward(), enabled: model.snapshot.canGoForward)
					control(model.snapshot.isLoading ? "xmark" : "arrow.clockwise",
					        command: model.snapshot.isLoading ? .stop() : .reload(),
					        enabled: model.snapshot.activeHandle != nil)
				}
			}
			.padding(.horizontal, 10)
			Button { model.perform(.editLocation) } label: {
				HStack(spacing: 6) {
					SidebarFavicon(image: model.snapshot.locationFavicon,
					               fallback: model.snapshot.locationURL.isEmpty ? "magnifyingglass" : "globe",
					               tint: colors.secondaryText)
					Text(location)
						.font(.system(size: 12.5))
						.foregroundColor(Color(nsColor: model.snapshot.locationURL.isEmpty ? colors.placeholder : colors.text))
						.lineLimit(1)
						.truncationMode(.tail)
					Spacer(minLength: 0)
				}
				.padding(.horizontal, 10)
				.frame(height: 36)
				.frame(maxWidth: .infinity)
				.contentShape(RoundedRectangle(cornerRadius: 12))
			}
			.buttonStyle(PlainButtonStyle())
			.focusable(false)
			.background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: locationHovered ? colors.locationHover : colors.location)))
			.overlay(alignment: .bottomLeading) {
				if model.snapshot.isLoading && model.snapshot.loadProgress > 0 && model.snapshot.loadProgress < 1 {
					GeometryReader { proxy in
						Rectangle()
							.fill(Color.accentColor)
							.frame(width: proxy.size.width * CGFloat(model.snapshot.loadProgress), height: 2)
							.frame(maxHeight: .infinity, alignment: .bottom)
					}
					.allowsHitTesting(false)
				}
			}
			.clipShape(RoundedRectangle(cornerRadius: 12))
			.onHover { locationHovered = $0 }
			.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: locationHovered)
			.accessibilityLabel(Text("Address: " + location))
			.help(model.snapshot.locationURL.isEmpty ? "Search or Enter URL" : model.snapshot.locationURL)
			.padding(.horizontal, 10)
		}
		.padding(.top, 10)
		.padding(.bottom, 10)
		.frame(height: 96)
	}

	private func control(_ symbol: String, command: BrowserCommand, enabled: Bool = true) -> some View {
		SidebarIconButton(symbol: symbol, label: command.title, foreground: colors.toolbarIcon,
		                  hoverFill: colors.hover, symbolSize: symbol == "sidebar.left" ? 16 : 14,
		                  enabled: enabled) { model.perform(command) }
	}
}
