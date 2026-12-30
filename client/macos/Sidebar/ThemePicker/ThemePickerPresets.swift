import Foundation
import SwiftUI

// MARK: - Multi-Page Preset Catalog & Strip

struct ThemePreset: Equatable {
	let primary: ThemeColorRGBA
	let secondaries: [ThemeColorRGBA]
	let isDefault: Bool

	init(hex: String, secondaryHexes: [String] = []) {
		self.primary = ThemePresetCatalog.rgba(hex: hex)
		self.secondaries = secondaryHexes.map { ThemePresetCatalog.rgba(hex: $0) }
		self.isDefault = false
	}

	static let defaultTheme = ThemePreset()

	private init() {
		self.primary = ThemeColorRGBA(red: 1.0, green: 1.0, blue: 1.0)
		self.secondaries = []
		self.isDefault = true
	}
}

struct ThemePresetPage: Equatable {
	let name: String
	let presets: [ThemePreset]
}

enum ThemePresetCatalog {
	static let pages: [ThemePresetPage] = [
		flatPage(
			"Solid",
			["F2EAE4", "F29BBB", "A6729D", "F25E6B", "FF3C19", "F2D66D", "73E59C", "7FB8D6", "666786"]
		),
		ThemePresetPage(
			name: "Gradients",
			presets: [
				ThemePreset(hex: "F2E9E3", secondaryHexes: ["F1E2E7", "EFF2E5"]),
				ThemePreset(hex: "EC8FBB", secondaryHexes: ["E68CE7", "E9AA9C"]),
				ThemePreset(hex: "A0689A", secondaryHexes: ["9F6A80", "886E9D"]),
				ThemePreset(hex: "F37C5A", secondaryHexes: ["F23B97", "EDF349"]),
				ThemePreset(hex: "F3ED6E", secondaryHexes: ["F6BB6D", "FAA68E"]),
				ThemePreset(hex: "B7FF79", secondaryHexes: ["DDEB78", "E3BD78"]),
				ThemePreset(hex: "72F2E6", secondaryHexes: ["69E7B9", "8C95E0"]),
				ThemePreset(hex: "938EDC", secondaryHexes: ["8DABDA", "8DBCD0"]),
				ThemePreset(hex: "666587", secondaryHexes: ["7D5F88", "628087"])
			]
		),
		flatPage(
			"Pastels",
			["FEFBFA", "FFE9F3", "F1D1EC", "FFCBD1", "FFE0D3", "FFF9E5", "DEFDEB", "DCF3FC", "C5C6E5"]
		),
		flatPage(
			"Muted",
			["4E3A5A", "693558", "8F4042", "B16D40", "D7B35D", "CDCCA4", "7AA982", "226149", "26456B"]
		),
		flatPage(
			"Grays",
			["FFFFFF", "E5E5E5", "CCCCCC", "B2B2B2", "808080", "666666", "333333", "1A1A1A", "000000"]
		)
	]

	private static func flatPage(_ name: String, _ hexes: [String]) -> ThemePresetPage {
		ThemePresetPage(name: name, presets: hexes.map { ThemePreset(hex: $0) })
	}

	static func rgba(hex: String) -> ThemeColorRGBA {
		var value: UInt64 = 0
		Scanner(string: hex).scanHexInt64(&value)
		let r = Double((value >> 16) & 0xFF) / 255.0
		let g = Double((value >> 8) & 0xFF) / 255.0
		let b = Double(value & 0xFF) / 255.0
		return ThemeColorRGBA(red: r, green: g, blue: b, alpha: 1.0)
	}

	static func initialPage(for theme: SpaceTheme) -> Int {
		if theme.style == .default || theme.colors.isEmpty {
			return 0
		}
		var bestPage: Int?
		var bestError = Double.greatestFiniteMagnitude
		for (pageIndex, page) in pages.enumerated() {
			for preset in page.presets where !preset.isDefault {
				let presetColors = [preset.primary] + preset.secondaries
				guard presetColors.count == theme.colors.count else { continue }
				var maxChannelDiff = 0.0
				var totalDiff = 0.0
				for (a, b) in zip(presetColors, theme.colors) {
					let dr = abs(a.red - b.red)
					let dg = abs(a.green - b.green)
					let db = abs(a.blue - b.blue)
					maxChannelDiff = max(maxChannelDiff, max(dr, max(dg, db)))
					totalDiff += dr + dg + db
				}
				if maxChannelDiff < 0.02 && totalDiff < bestError {
					bestError = totalDiff
					bestPage = pageIndex
				}
			}
		}
		if let bestPage {
			return bestPage
		}
		return theme.colors.count > 1 ? 1 : 0
	}
}

struct ThemePresetStrip: View {
	@Binding var page: Int
	let isDark: Bool
	var onSelectPreset: (ThemePreset) -> Void
	var onSelectDefault: () -> Void

	@State private var hoveredChevronDelta: Int?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	init(
		page: Binding<Int>,
		isDark: Bool,
		onSelectPreset: @escaping (ThemePreset) -> Void,
		onSelectDefault: @escaping () -> Void
	) {
		self._page = page
		self.isDark = isDark
		self.onSelectPreset = onSelectPreset
		self.onSelectDefault = onSelectDefault
	}

	private static let dotSize: CGFloat = 20
	private static let dotGap: CGFloat = 4.5
	private static let chevronWidth: CGFloat = 22
	private static let pageSlideSpring = Animation.spring(response: 0.30, dampingFraction: 0.92)

	private var ink: Color {
		isDark ? .white : .black
	}

	var body: some View {
		GeometryReader { proxy in
			let totalWidth = max(1, proxy.size.width)
			let trackWidth = max(1, totalWidth - Self.chevronWidth * 2)
			let clampedPage = min(max(0, page), ThemePresetCatalog.pages.count - 1)
			let fadeRatio = min(0.06, 4.0 / trackWidth)

			HStack(spacing: 0) {
				chevronButton(delta: -1, clampedPage: clampedPage)

				HStack(spacing: 0) {
					ForEach(ThemePresetCatalog.pages.indices, id: \.self) { pageIdx in
						let presetPage = ThemePresetCatalog.pages[pageIdx]
						let isActivePage = pageIdx == clampedPage
						HStack(spacing: Self.dotGap) {
							ForEach(presetPage.presets.indices, id: \.self) { itemIdx in
								let preset = presetPage.presets[itemIdx]
								presetSwatchButton(
									preset: preset,
									label: preset.isDefault
										? "Default Theme"
										: "\(presetPage.name) \(itemIdx + 1)"
								)
								.allowsHitTesting(isActivePage)
								.accessibilityHidden(!isActivePage)
							}
						}
						.frame(width: trackWidth)
					}
				}
				.fixedSize()
				.offset(x: -CGFloat(clampedPage) * trackWidth)
				.frame(width: trackWidth, alignment: .leading)
				.mask {
					LinearGradient(
						stops: [
							.init(color: .clear, location: 0),
							.init(color: .black, location: fadeRatio),
							.init(color: .black, location: 1 - fadeRatio),
							.init(color: .clear, location: 1)
						],
						startPoint: .leading,
						endPoint: .trailing
					)
				}

				chevronButton(delta: 1, clampedPage: clampedPage)
			}
		}
		.frame(height: 26)
	}

	private func chevronButton(delta: Int, clampedPage: Int) -> some View {
		let targetPage = clampedPage + delta
		let canStep = ThemePresetCatalog.pages.indices.contains(targetPage)
		let isHovered = canStep && hoveredChevronDelta == delta
		return Button {
			guard canStep else { return }
			if reduceMotion || ArcMotion.shouldReduceMotion {
				page = targetPage
			} else {
				withAnimation(Self.pageSlideSpring) {
					page = targetPage
				}
			}
		} label: {
			Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(ink.opacity(canStep ? 0.68 : 0.24))
				.frame(width: Self.chevronWidth, height: 24)
				.background(
					RoundedRectangle(cornerRadius: 6, style: .continuous)
						.fill(ink.opacity(isHovered ? (isDark ? 0.14 : 0.08) : 0.0))
				)
				.contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.disabled(!canStep)
		.onHover { hovering in
			if hovering {
				hoveredChevronDelta = delta
			} else if hoveredChevronDelta == delta {
				hoveredChevronDelta = nil
			}
		}
		.accessibilityLabel(Text(delta < 0 ? "Previous Color Presets" : "Next Color Presets"))
	}

	private func presetSwatchButton(preset: ThemePreset, label: String) -> some View {
		Button {
			if preset.isDefault {
				onSelectDefault()
			} else {
				onSelectPreset(preset)
			}
		} label: {
			let main = Color(red: preset.primary.red, green: preset.primary.green, blue: preset.primary.blue)
			let stops = [main] + preset.secondaries.reversed().map {
				Color(red: $0.red, green: $0.green, blue: $0.blue)
			}
			Circle()
				.fill(
					LinearGradient(
						colors: stops.count == 1 ? [main, main] : stops,
						startPoint: .topLeading,
						endPoint: .bottomTrailing
					)
				)
				.frame(width: Self.dotSize, height: Self.dotSize)
				.overlay(
					Circle()
						.strokeBorder(Color.black.opacity(isDark ? 0.20 : 0.14), lineWidth: 1.0)
				)
				.contentShape(Circle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.help(label)
		.accessibilityLabel(Text(label))
	}
}
