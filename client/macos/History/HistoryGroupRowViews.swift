import AppKit
import SwiftUI

// MARK: - Reusable History Cluster & Site Group Views

struct HistoryVisitClusterView: View {
	let cluster: HistoryVisitCluster
	let isExpanded: Bool
	let favicon: NSImage?
	let timeDisplay: String
	let embedded: Bool
	let colors: BrowserColors
	let onToggleExpand: () -> Void
	let onFilterDomain: () -> Void
	let onDeleteSite: () -> Void

	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	var body: some View {
		let slotSize = embedded ? HistoryLayoutMetrics.faviconSlotSize : HistoryLayoutMetrics.compactFaviconSlotSize
		let iconSize = embedded ? HistoryLayoutMetrics.faviconSize : HistoryLayoutMetrics.compactFaviconSize
		HStack(spacing: HistoryLayoutMetrics.rowIconTextSpacing) {
			HistoryFaviconView(favicon: favicon, secondaryInk: secondaryInk, size: iconSize)
				.frame(width: slotSize, height: slotSize)

			VStack(alignment: .leading, spacing: HistoryLayoutMetrics.rowTitleSubtitleSpacing) {
				Text(cluster.domain)
					.font(.system(size: HistoryLayoutMetrics.rowTitleFontSize, weight: .medium))
					.foregroundColor(primaryInk)
					.lineLimit(1)
					.truncationMode(.tail)

				Text("\(cluster.pageCount) visits · \(timeDisplay)")
					.font(.system(size: HistoryLayoutMetrics.rowSubtitleFontSize))
					.foregroundColor(secondaryInk.opacity(0.84))
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			HStack(spacing: 6) {
				if hovered {
					Button(action: onDeleteSite) {
						Image(systemName: "xmark")
							.font(.system(size: 10, weight: .semibold))
							.foregroundColor(secondaryInk)
							.frame(width: 22, height: 22)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Delete all from \(cluster.domain)")
					.transition(.opacity)
				}

				Image(systemName: "chevron.right")
					.font(.system(size: 10, weight: .semibold))
					.foregroundColor(secondaryInk.opacity(hovered ? 0.85 : 0.55))
					.rotationEffect(.degrees(isExpanded ? 90 : 0))
					.frame(width: 14, height: 14)
			}
		}
		.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
		.padding(.vertical, HistoryLayoutMetrics.rowVerticalPadding)
		.background(
			RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous)
				.fill(
					hovered
						? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
						: Color.clear
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous))
		.onTapGesture {
			onToggleExpand()
		}
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.contextMenu {
			Button(isExpanded ? "Collapse Group" : "Expand Group") {
				onToggleExpand()
			}
			Button("Only Show \(cluster.domain)") {
				onFilterDomain()
			}
			Divider()
			Button("Delete All from \(cluster.domain)…", role: .destructive) {
				onDeleteSite()
			}
		}
	}
}

struct HistorySiteGroupRowView: View {
	let group: HistorySiteGroup
	let isExpanded: Bool
	let favicon: NSImage?
	let latestTimeDisplay: String
	let embedded: Bool
	let colors: BrowserColors
	let onToggleExpand: () -> Void
	let onFilterDomain: () -> Void
	let onDeleteSite: () -> Void

	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var subtitleText: String {
		let unit = group.pageCount == 1 ? "visit" : "visits"
		return "\(group.pageCount) \(unit) · \(latestTimeDisplay)"
	}

	var body: some View {
		let slotSize = embedded ? HistoryLayoutMetrics.faviconSlotSize : HistoryLayoutMetrics.compactFaviconSlotSize
		let iconSize = embedded ? HistoryLayoutMetrics.faviconSize : HistoryLayoutMetrics.compactFaviconSize
		HStack(spacing: HistoryLayoutMetrics.rowIconTextSpacing) {
			HistoryFaviconView(favicon: favicon, secondaryInk: secondaryInk, size: iconSize)
				.frame(width: slotSize, height: slotSize)

			VStack(alignment: .leading, spacing: HistoryLayoutMetrics.rowTitleSubtitleSpacing) {
				Text(group.domain)
					.font(.system(size: HistoryLayoutMetrics.rowTitleFontSize, weight: .medium))
					.foregroundColor(primaryInk)
					.lineLimit(1)
					.truncationMode(.tail)

				Text(subtitleText)
					.font(.system(size: HistoryLayoutMetrics.rowSubtitleFontSize))
					.foregroundColor(secondaryInk.opacity(0.84))
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			HStack(spacing: 4) {
				Button(action: onDeleteSite) {
					Image(systemName: "xmark")
						.font(.system(size: 10, weight: .semibold))
						.foregroundColor(secondaryInk)
						.frame(width: 22, height: 22)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.opacity(hovered ? 1 : 0)
				.allowsHitTesting(hovered)
				.help("Delete all from \(group.domain)")

				Image(systemName: "chevron.right")
					.font(.system(size: 10, weight: .semibold))
					.foregroundColor(secondaryInk.opacity(hovered ? 0.85 : 0.55))
					.rotationEffect(.degrees(isExpanded ? 90 : 0))
					.frame(width: 14, height: 14)
			}
		}
		.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
		.padding(.vertical, HistoryLayoutMetrics.rowVerticalPadding)
		.background(
			RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous)
				.fill(
					hovered
						? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
						: Color.clear
				)
		)
		.contentShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous))
		.onTapGesture {
			onToggleExpand()
		}
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.contextMenu {
			Button(isExpanded ? "Collapse Site" : "Expand Site") {
				onToggleExpand()
			}
			Button("Only Show \(group.domain)") {
				onFilterDomain()
			}
			Divider()
			Button("Delete All from \(group.domain)…", role: .destructive) {
				onDeleteSite()
			}
		}
	}
}

struct HistorySiteExpandedEntriesList<RowContent: View>: View {
	let entries: [HistoryStreamItem]
	let colors: BrowserColors
	let guideSpacing: CGFloat
	let reduceMotion: Bool
	@ViewBuilder let rowContent: (HistoryStreamItem) -> RowContent

	var body: some View {
		HStack(alignment: .top, spacing: guideSpacing) {
			RoundedRectangle(cornerRadius: 0.75)
				.fill(Color(nsColor: colors.border).opacity(0.32))
				.frame(width: 1.25)
				.padding(.leading, HistoryLayoutMetrics.rowHorizontalPadding + HistoryLayoutMetrics.faviconSlotSize / 2)
				.padding(.vertical, 4)

			VStack(alignment: .leading, spacing: 1) {
				ForEach(entries) { entry in
					rowContent(entry)
				}
			}
		}
		.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
	}
}
