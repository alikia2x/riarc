import AppKit
import SwiftUI

struct SidebarHeaderView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var locationHovered = false
	@State private var showingSiteControls = false

	static func displayHost(for rawURL: String) -> String {
		guard !rawURL.isEmpty else { return "Search or Enter URL..." }
		if let host = URL(string: rawURL)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return rawURL
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var isEmptyLocation: Bool {
		model.snapshot.locationURL.isEmpty
	}

	private var location: String {
		Self.displayHost(for: model.snapshot.locationURL)
	}

	private var showZoomPill: Bool {
		!isEmptyLocation && abs(model.snapshot.zoomFactor - 1.0) > 0.01
	}

	private var zoomLabel: String {
		"\(Int((model.snapshot.zoomFactor * 100).rounded()))%"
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

			HStack(spacing: 4) {
				Button {
					model.openInlineURLBar()
				} label: {
					HStack(spacing: 6) {
						if isEmptyLocation {
							Image(systemName: "magnifyingglass")
								.font(.system(size: 11.5, weight: .medium))
								.foregroundColor(Color(nsColor: colors.placeholder))
						}
						Text(location)
							.font(.system(size: 12.5))
							.foregroundColor(Color(nsColor: isEmptyLocation ? colors.placeholder : colors.text))
							.lineLimit(1)
							.truncationMode(.tail)
						Spacer(minLength: 0)
					}
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.contentShape(Rectangle())
				}
				.buttonStyle(PlainButtonStyle())
				.focusable(false)
				.accessibilityLabel(Text("Address: " + location))
				.help(isEmptyLocation ? "Search or Enter URL" : model.snapshot.locationURL)

				if showZoomPill {
					Button {
						model.resetZoom()
					} label: {
						Text(zoomLabel)
							.font(.system(size: 10.5, weight: .medium))
							.foregroundColor(Color(nsColor: colors.secondaryText))
							.padding(.horizontal, 5)
							.padding(.vertical, 2)
							.background(
								Capsule()
									.fill(Color(nsColor: colors.hover))
							)
					}
					.buttonStyle(PlainButtonStyle())
					.focusable(false)
					.help("Reset Zoom to 100%")
					.accessibilityLabel(Text("Zoom \(zoomLabel)"))
				}

				if !isEmptyLocation {
					Button {
						model.copyCleanURL()
					} label: {
						Image(systemName: "link")
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(Color(nsColor: colors.secondaryText))
							.frame(width: 22, height: 22)
							.contentShape(RoundedRectangle(cornerRadius: 6))
					}
					.buttonStyle(PlainButtonStyle())
					.focusable(false)
					.help("Copy Clean URL")
					.accessibilityLabel(Text("Copy Clean URL"))

					Button {
						showingSiteControls = true
					} label: {
						Image(systemName: "slider.horizontal.3")
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(Color(nsColor: colors.secondaryText))
							.frame(width: 22, height: 22)
							.contentShape(RoundedRectangle(cornerRadius: 6))
					}
					.buttonStyle(PlainButtonStyle())
					.focusable(false)
					.help("Site Controls")
					.accessibilityLabel(Text("Site Controls"))
					.popover(isPresented: $showingSiteControls, arrowEdge: .bottom) {
						SidebarSiteControlsView(model: model, isPresented: $showingSiteControls)
					}
				}
			}
			.padding(.horizontal, 10)
			.frame(height: 36)
			.frame(maxWidth: .infinity)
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
