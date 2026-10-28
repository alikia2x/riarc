import AppKit
import SwiftUI

struct SidebarHeaderView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var locationHovered = false

	private var colors: BrowserColors { BrowserColors(isDark: colorScheme == .dark) }
	private var location: String {
		let url = model.snapshot.locationURL
		return url.isEmpty ? "Search or Enter URL..." : (URL(string: url)?.host ?? url)
	}

	var body: some View {
		VStack(spacing: 8) {
			HStack(spacing: 0) {
				Color.clear.frame(width: 68, height: 24)
				control("sidebar.left", label: "Toggle Sidebar", action: "sidebar")
				Spacer(minLength: 4)
				HStack(spacing: 4) {
					control("arrow.left", label: "Back", action: "back")
					control("arrow.right", label: "Forward", action: "forward")
					control("arrow.clockwise", label: "Reload", action: "reload")
				}
			}
			.padding(.horizontal, 12)
			Button { model.perform("location") } label: {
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
				.frame(height: 32)
				.frame(maxWidth: .infinity)
				.contentShape(RoundedRectangle(cornerRadius: 8))
			}
			.buttonStyle(PlainButtonStyle())
			.background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: locationHovered ? colors.locationHover : colors.location)))
			.onHover { locationHovered = $0 }
			.animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: locationHovered)
			.accessibilityLabel(Text("Address: " + location))
			.help(model.snapshot.locationURL.isEmpty ? "Search or Enter URL" : model.snapshot.locationURL)
			.padding(.horizontal, 10)
		}
		.padding(.top, 10)
		.padding(.bottom, 10)
		.frame(height: 84)
	}

	private func control(_ symbol: String, label: String, action: String) -> some View {
		SidebarIconButton(symbol: symbol, label: label, foreground: colors.toolbarIcon,
		                  hoverFill: colors.hover) { model.perform(action) }
	}
}
