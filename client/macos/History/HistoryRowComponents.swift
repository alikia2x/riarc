import AppKit
import SwiftUI

// MARK: - Reusable History Row & Shared Supporting Views

struct HistoryRowView: View {
	let entry: HistoryStreamItem
	let domain: String
	let favicon: NSImage?
	let timeDisplay: String
	let archivedMatch: HistoryArchivedMatch?
	let isSelected: Bool
	let compactHost: Bool
	let embedded: Bool
	let colors: BrowserColors
	var showFullURL: Bool = false
	let onClick: (NSEvent.ModifierFlags) -> Void
	let onFilterDomain: () -> Void
	let onRestoreArchive: () -> Void
	let onCopyLink: () -> Void
	let onToggleSelect: () -> Void
	let onDelete: () -> Void
	let onDeleteSite: () -> Void

	@State private var hovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var rowFill: Color {
		if isSelected {
			return embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.16)
		}
		if hovered {
			return embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.055)
		}
		return .clear
	}

	private var subtitleText: String {
		var parts: [String] = []
		if showFullURL {
			let cleaned = SidebarRecentArchivesView.cleanDisplayURL(for: entry.url)
			if !cleaned.isEmpty {
				parts.append(cleaned)
			}
		} else if !compactHost, !domain.isEmpty {
			parts.append(domain)
		}
		parts.append(timeDisplay)
		if showFullURL, let archivedMatch {
			parts.append("Archived in \(archivedMatch.badgeLabel)")
		}
		return parts.joined(separator: " · ")
	}

	var body: some View {
		let slotSize = embedded ? HistoryLayoutMetrics.faviconSlotSize : HistoryLayoutMetrics.compactFaviconSlotSize
		let iconSize = embedded ? HistoryLayoutMetrics.faviconSize : HistoryLayoutMetrics.compactFaviconSize
		ZStack(alignment: .trailing) {
			HStack(spacing: HistoryLayoutMetrics.rowIconTextSpacing) {
				if isSelected {
					Image(systemName: "checkmark.circle.fill")
						.font(.system(size: 14.5, weight: .semibold))
						.foregroundColor(primaryInk)
						.frame(width: slotSize, height: slotSize)
				} else {
					HistoryFaviconView(favicon: favicon, secondaryInk: secondaryInk, size: iconSize)
						.frame(width: slotSize, height: slotSize)
				}

				VStack(alignment: .leading, spacing: HistoryLayoutMetrics.rowTitleSubtitleSpacing) {
					Text(entry.displayTitle)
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
				.mask(
					Group {
						if hovered {
							HStack(spacing: 0) {
								Color.black
								LinearGradient(
									colors: [.black, .clear],
									startPoint: .leading,
									endPoint: .trailing
								)
								.frame(width: 24)
								Color.clear
									.frame(width: showFullURL ? 48 : 26)
							}
						} else {
							Color.black
						}
					}
				)
			}
			.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
			.padding(.vertical, HistoryLayoutMetrics.rowVerticalPadding)
			.contentShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous))
			.onTapGesture {
				let modifiers = NSApp?.currentEvent?.modifierFlags ?? []
				onClick(modifiers)
			}

			if hovered {
				HStack(spacing: 2) {
					if showFullURL {
						Button(action: onCopyLink) {
							Image(systemName: "link")
								.font(.system(size: 11, weight: .medium))
								.foregroundColor(secondaryInk)
								.frame(width: 22, height: 22)
						}
						.buttonStyle(.plain)
						.focusable(false)
						.help("Copy Link")
						.accessibilityLabel(Text("Copy Link for \(entry.displayTitle)"))
					}

					Button(action: onDelete) {
						Image(systemName: "xmark")
							.font(.system(size: 10.5, weight: .semibold))
							.foregroundColor(secondaryInk)
							.frame(width: 22, height: 22)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Remove from History")
					.accessibilityLabel(Text("Remove \(entry.displayTitle)"))
				}
				.padding(.trailing, HistoryLayoutMetrics.rowHorizontalPadding)
				.transition(.opacity)
			}
		}
		.background(
			RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous)
				.fill(rowFill)
		)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.contextMenu {
			Button("Open") {
				onClick([])
			}
			Button("Copy Link") {
				onCopyLink()
			}
			if !domain.isEmpty {
				Button("Only Show \(domain)") {
					onFilterDomain()
				}
			}
			if let archivedMatch {
				Button("Restore Archived Tab (\(archivedMatch.badgeLabel))") {
					onRestoreArchive()
				}
			}
			Divider()
			Button(isSelected ? "Deselect" : "Select") {
				onToggleSelect()
			}
			Button("Remove from History", role: .destructive) {
				onDelete()
			}
			if !domain.isEmpty {
				Button("Delete All from \(domain)…", role: .destructive) {
					onDeleteSite()
				}
			}
		}
	}
}

extension HistoryRowView {
	static func streamRow(
		entry: HistoryStreamItem,
		sidebarModel: SidebarViewModel,
		historyModel: SidebarHistoryViewModel,
		filterState: HistoryBrowserFilterState,
		archivedLookup: [String: HistoryArchivedMatch],
		visibleOrderedEntryIDs: [String],
		timeDisplay: String,
		compactHost: Bool,
		embedded: Bool,
		colors: BrowserColors,
		showFullURL: Bool = false,
		requestFaviconOnAppear: Bool = false,
		onDidOpen: @escaping () -> Void = {},
		onDidRestoreArchive: @escaping () -> Void = {},
		onRequestSiteDeletion: @escaping (String) -> Void
	) -> some View {
		let domain = HistoryURLNormalizer.normalizedDomain(for: entry.url)
		let archivedMatch = archivedLookup[HistoryURLNormalizer.canonicalKey(for: entry.url)]

		return HistoryRowView(
			entry: entry,
			domain: domain,
			favicon: historyModel.cachedFavicon(for: entry.url),
			timeDisplay: timeDisplay,
			archivedMatch: archivedMatch,
			isSelected: filterState.selection.contains(entry.id),
			compactHost: compactHost,
			embedded: embedded,
			colors: colors,
			showFullURL: showFullURL,
			onClick: { modifiers in
				if filterState.selection.handleClick(
					entryID: entry.id,
					modifiers: modifiers,
					orderedVisibleIDs: visibleOrderedEntryIDs
				) {
					return
				}
				historyModel.openEntry(entry)
				onDidOpen()
			},
			onFilterDomain: {
				if !domain.isEmpty {
					filterState.applySiteFilter(domain)
				}
			},
			onRestoreArchive: {
				if let match = archivedMatch {
					sidebarModel.restoreArchivedTab(match.archive.id)
					onDidRestoreArchive()
				}
			},
			onCopyLink: {
				DefaultClipboard.make().writeString(entry.url)
			},
			onToggleSelect: {
				filterState.selection.toggle(entry.id)
			},
			onDelete: {
				filterState.selection.selectedIDs.remove(entry.id)
				historyModel.deleteEntry(entry)
			},
			onDeleteSite: {
				if !domain.isEmpty {
					onRequestSiteDeletion(domain)
				}
			}
		)
		.onAppear {
			if requestFaviconOnAppear {
				historyModel.requestFaviconIfNeeded(for: entry.url)
			}
		}
	}
}

struct HistoryFaviconView: View {
	let favicon: NSImage?
	let secondaryInk: Color
	let size: CGFloat

	var body: some View {
		Group {
			if let favicon {
				Image(nsImage: favicon)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.frame(width: size, height: size)
					.clipShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.faviconCornerRadius, style: .continuous))
			} else {
				Image(systemName: "globe")
					.font(.system(size: size - 2.5, weight: .regular))
					.foregroundColor(secondaryInk.opacity(0.68))
					.frame(width: size, height: size)
			}
		}
	}
}

struct HistoryScrollEdgeFadeMask: View {
	var body: some View {
		VStack(spacing: 0) {
			LinearGradient(
				colors: [.clear, .black],
				startPoint: .top,
				endPoint: .bottom
			)
			.frame(height: HistoryLayoutMetrics.scrollFadeHeight)

			Color.black

			LinearGradient(
				colors: [.black, .clear],
				startPoint: .top,
				endPoint: .bottom
			)
			.frame(height: 16)
		}
	}
}

struct HistoryHostWindowReader: NSViewRepresentable {
	let onWindowChanged: (NSWindow?) -> Void

	func makeNSView(context: Context) -> WindowObserverNSView {
		let view = WindowObserverNSView()
		view.onWindowChanged = onWindowChanged
		return view
	}

	func updateNSView(_ nsView: WindowObserverNSView, context: Context) {
		nsView.onWindowChanged = onWindowChanged
		if nsView.window !== nsView.lastReportedWindow {
			nsView.lastReportedWindow = nsView.window
			DispatchQueue.main.async {
				onWindowChanged(nsView.window)
			}
		}
	}

	final class WindowObserverNSView: NSView {
		var onWindowChanged: ((NSWindow?) -> Void)?
		weak var lastReportedWindow: NSWindow?

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			lastReportedWindow = window
			let currentWindow = window
			DispatchQueue.main.async { [weak self] in
				self?.onWindowChanged?(currentWindow)
			}
		}
	}
}
