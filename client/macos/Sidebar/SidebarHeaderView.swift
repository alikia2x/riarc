import AppKit
import SwiftUI

struct SidebarHeaderView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var locationHovered = false
	@State private var showingSiteControls = false
	@State private var showCopiedFeedback = false
	@State private var activeCopiedToken = 0

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var location: String {
		let url = model.snapshot.locationURL
		return url.isEmpty ? "Search or Enter URL..." : (URL(string: url)?.host ?? url)
	}

	private var siteControlSymbol: String {
		switch URL(string: model.snapshot.locationURL)?.scheme?.lowercased() {
		case "https":
			return "lock.fill"
		case "http":
			return "exclamationmark.shield"
		default:
			return "slider.horizontal.3"
		}
	}

	private var showZoomPill: Bool {
		abs(model.snapshot.zoomFactor - 1.0) > 0.01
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
					showingSiteControls = true
				} label: {
					Image(systemName: siteControlSymbol)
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

				Button { model.perform(.editLocation) } label: {
					HStack(spacing: 5) {
						if let favicon = model.snapshot.locationFavicon {
							SidebarFavicon(image: favicon, fallback: "globe", tint: colors.secondaryText)
						}
						Text(location)
							.font(.system(size: 12.5))
							.foregroundColor(Color(nsColor: model.snapshot.locationURL.isEmpty ? colors.placeholder : colors.text))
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
				.help(model.snapshot.locationURL.isEmpty ? "Search or Enter URL" : model.snapshot.locationURL)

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

				if !model.snapshot.locationURL.isEmpty {
					Button {
						model.copyCleanURL()
					} label: {
						Group {
							if showCopiedFeedback {
								HStack(spacing: 3) {
									Image(systemName: "checkmark")
										.font(.system(size: 10, weight: .semibold))
									Text("Copied")
										.font(.system(size: 10.5, weight: .medium))
								}
								.foregroundColor(Color.accentColor)
								.padding(.horizontal, 5)
								.padding(.vertical, 2)
								.background(
									Capsule()
										.fill(Color.accentColor.opacity(0.14))
								)
							} else {
								Image(systemName: "link")
									.font(.system(size: 11.5, weight: .medium))
									.foregroundColor(Color(nsColor: colors.secondaryText))
									.frame(width: 22, height: 22)
									.contentShape(RoundedRectangle(cornerRadius: 6))
							}
						}
					}
					.buttonStyle(PlainButtonStyle())
					.focusable(false)
					.help("Copy Clean URL")
					.accessibilityLabel(Text("Copy Clean URL"))
				}
			}
			.padding(.horizontal, 8)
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
		.onChange(of: model.snapshot.copiedCleanURLToken) { _, newToken in
			guard newToken > 0 else { return }
			activeCopiedToken = newToken
			showCopiedFeedback = true
			DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
				if activeCopiedToken == newToken {
					showCopiedFeedback = false
				}
			}
		}
	}

	private func control(_ symbol: String, command: BrowserCommand, enabled: Bool = true) -> some View {
		SidebarIconButton(symbol: symbol, label: command.title, foreground: colors.toolbarIcon,
		                  hoverFill: colors.hover, symbolSize: symbol == "sidebar.left" ? 16 : 14,
		                  enabled: enabled) { model.perform(command) }
	}
}
