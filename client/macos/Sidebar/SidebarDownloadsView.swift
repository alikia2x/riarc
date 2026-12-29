import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DownloadDateSection: Identifiable, Equatable {
	let id: String
	let dayStart: Date
	let title: String
	let downloads: [DownloadRecord]
}

enum DownloadKindFilter: String, CaseIterable, Identifiable, Equatable, Sendable {
	case images
	case movies
	case audio
	case archives
	case diskImages
	case documents

	var id: String { rawValue }

	var title: String {
		switch self {
		case .images: return "Images"
		case .movies: return "Movies"
		case .audio: return "Audio"
		case .archives: return "Archives"
		case .diskImages: return "Disk Images"
		case .documents: return "Documents"
		}
	}

	func matches(_ record: DownloadRecord) -> Bool {
		let ext = (record.fileName as NSString).pathExtension.lowercased()
		let mime = record.mimeType.lowercased()
		switch self {
		case .images:
			if mime.hasPrefix("image/") { return true }
			return ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "svg", "tiff", "tif", "bmp"].contains(ext)
		case .movies:
			if mime.hasPrefix("video/") { return true }
			return ["mov", "mp4", "m4v", "mkv", "webm", "avi"].contains(ext)
		case .audio:
			if mime.hasPrefix("audio/") { return true }
			return ["mp3", "wav", "m4a", "flac", "aac", "ogg", "opus"].contains(ext)
		case .archives:
			return ["zip", "tar", "gz", "tgz", "rar", "7z", "bz2", "xz"].contains(ext)
				|| mime.contains("zip")
				|| mime.contains("gzip")
				|| mime.contains("archive")
				|| mime.contains("compressed")
		case .diskImages:
			return ["dmg", "iso", "sparseimage", "sparsebundle", "pkg", "mpkg"].contains(ext)
				|| mime.contains("diskimage")
		case .documents:
			return ["pdf", "doc", "docx", "pages", "rtf", "txt", "md", "xls", "xlsx", "csv", "numbers", "ppt", "pptx", "key"].contains(ext)
				|| mime == "application/pdf"
				|| mime.hasPrefix("text/")
		}
	}
}

enum DownloadFileIcon {
	private static let typeIconCacheLock = NSLock()
	private static var typeIconsByExtension: [String: NSImage] = [:]
	private static let genericDataIcon: NSImage = NSWorkspace.shared.icon(for: .data)

	static func typeIcon(forFileName fileName: String) -> NSImage {
		let ext = (fileName as NSString).pathExtension.lowercased()
		guard !ext.isEmpty else {
			return genericDataIcon
		}
		typeIconCacheLock.lock()
		if let cached = typeIconsByExtension[ext] {
			typeIconCacheLock.unlock()
			return cached
		}
		typeIconCacheLock.unlock()

		let resolved: NSImage
		if let utType = UTType(filenameExtension: ext) {
			resolved = NSWorkspace.shared.icon(for: utType)
		} else {
			resolved = genericDataIcon
		}
		typeIconCacheLock.lock()
		typeIconsByExtension[ext] = resolved
		typeIconCacheLock.unlock()
		return resolved
	}

	static func icon(for record: DownloadRecord) -> NSImage {
		icon(forPath: record.targetPath, fileName: record.fileName)
	}

	static func icon(forPath rawPath: String, fileName: String) -> NSImage {
		if let cached = LocalFileMetadataCache.shared.cachedIcon(forPath: rawPath) {
			return cached
		}
		return typeIcon(forFileName: fileName)
	}
}

enum DownloadFormatting {
	static let byteFormatter: ByteCountFormatter = {
		let formatter = ByteCountFormatter()
		formatter.countStyle = .file
		return formatter
	}()

	static let fullRelativeFormatter: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .full
		return formatter
	}()

	static func byteSummary(for record: DownloadRecord) -> String {
		let received = byteFormatter.string(fromByteCount: max(0, record.receivedBytes))
		if record.totalBytes > 0 {
			let total = byteFormatter.string(fromByteCount: record.totalBytes)
			if record.state == .completed && record.receivedBytes >= record.totalBytes {
				return total
			}
			return "\(received) / \(total)"
		}
		return record.receivedBytes > 0 ? received : ""
	}

	static func relativeAge(for date: Date, relativeTo now: Date = Date()) -> String {
		let elapsed = now.timeIntervalSince(date)
		if elapsed < 45 {
			return "Just now"
		}
		return fullRelativeFormatter.localizedString(for: date, relativeTo: now)
	}

	static func hoverTimestamp(for record: DownloadRecord, relativeTo now: Date = Date()) -> String {
		switch record.state {
		case .inProgress:
			let bytes = byteSummary(for: record)
			if record.isPaused {
				return bytes.isEmpty ? "Paused" : "\(bytes) · Paused"
			}
			return bytes.isEmpty ? "Downloading" : bytes
		case .completed:
			return relativeAge(for: record.updatedAt, relativeTo: now)
		case .cancelled:
			return "Cancelled"
		case .failed:
			return "Failed"
		}
	}

	static func fileKindLabel(for record: DownloadRecord) -> String {
		let ext = (record.fileName as NSString).pathExtension.lowercased()
		let mime = record.mimeType.lowercased()

		if ["dmg", "iso", "sparseimage", "sparsebundle"].contains(ext) || mime.contains("diskimage") {
			return "Disk Image"
		}
		if ext == "zip" {
			return "Zip Archive"
		}
		if ["tar", "gz", "tgz", "rar", "7z", "bz2", "xz"].contains(ext)
			|| mime.contains("gzip")
			|| mime.contains("x-tar")
			|| mime.contains("x-rar")
			|| mime.contains("7z") {
			return "Archive"
		}
		if ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "svg", "tiff", "tif", "bmp"].contains(ext)
			|| mime.hasPrefix("image/") {
			return "Image"
		}
		if ["mov", "mp4", "m4v", "mkv", "webm", "avi"].contains(ext) || mime.hasPrefix("video/") {
			return "Movie"
		}
		if ["mp3", "wav", "m4a", "flac", "aac", "ogg", "opus"].contains(ext) || mime.hasPrefix("audio/") {
			return "Audio"
		}
		if ext == "pdf" || mime == "application/pdf" {
			return "PDF"
		}
		if ["pkg", "mpkg"].contains(ext) {
			return "Installer"
		}
		if ext == "app" {
			return "Application"
		}
		if ["doc", "docx", "pages", "rtf"].contains(ext) {
			return "Document"
		}
		if ["xls", "xlsx", "csv", "numbers"].contains(ext) {
			return "Spreadsheet"
		}
		if ["ppt", "pptx", "key"].contains(ext) {
			return "Presentation"
		}
		return "Download"
	}

	static func sourceDomain(for rawURL: String) -> String? {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let url = URL(string: trimmed),
		      let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
		      !host.isEmpty else {
			return nil
		}
		let lowered = host.lowercased()
		return lowered.hasPrefix("www.") ? String(lowered.dropFirst(4)) : lowered
	}

	static func librarySubtitle(for record: DownloadRecord, fileExists: Bool = true) -> String {
		switch record.state {
		case .inProgress:
			let bytes = byteSummary(for: record)
			if record.isPaused {
				return bytes.isEmpty ? "Paused" : "\(bytes) · Paused"
			}
			return bytes.isEmpty ? "Downloading" : bytes
		case .cancelled:
			return "Cancelled"
		case .failed:
			return "Failed"
		case .completed:
			if !fileExists {
				return "File deleted or moved"
			}
			let kind = fileKindLabel(for: record)
			if let domain = sourceDomain(for: record.sourceURL) {
				let normalizedKind = (kind == "Zip Archive") ? "Archive" : kind
				return "\(normalizedKind) from \(domain)"
			}
			return kind
		}
	}
}

private struct DownloadSlimProgressBar: View {
	let fraction: Double?
	let colors: BrowserColors

	var body: some View {
		GeometryReader { geometry in
			let clamped = min(1.0, max(0.0, fraction ?? 0.35))
			ZStack(alignment: .leading) {
				Capsule()
					.fill(colors.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.09))

				Capsule()
					.fill(Color(nsColor: colors.text).opacity(fraction == nil ? 0.45 : 0.78))
					.frame(width: max(6, geometry.size.width * clamped))
			}
		}
		.frame(height: 3)
	}
}

private struct FinderURLDragModifier: ViewModifier {
	let url: URL?

	@ViewBuilder
	func body(content: Content) -> some View {
		if let url {
			content.onDrag {
				NSItemProvider(contentsOf: url) ?? NSItemProvider()
			}
		} else {
			content
		}
	}
}

struct SidebarDownloadsStackView: View {
	static let thumbnailSize = CGSize(width: 40, height: 40)
	static let thumbnailCornerRadius: CGFloat = 8
	static let rowSpacing: CGFloat = 6
	static let topGradientPadding: CGFloat = 44
	static let bottomBarOverlapHeight: CGFloat = SidebarSpaceSwitcherView.height

	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var stackItems: [LibraryQuickStackItem] {
		model.quickStackItems
	}

	private var scrimBaseColor: NSColor {
		let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
		if activeTheme.style != .default {
			let resolved = BrowserAppearance.resolveTheme(activeTheme, effectiveAppearance: appearance)
			if let base = resolved.solidColor ?? resolved.gradientColors.first {
				return base.usingColorSpace(.sRGB) ?? base
			}
		}
		return colors.isDark
			? NSColor(srgbRed: 0.11, green: 0.11, blue: 0.115, alpha: 1.0)
			: NSColor(srgbRed: 0.94, green: 0.94, blue: 0.955, alpha: 1.0)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Self.rowSpacing) {
			ForEach(stackItems) { item in
				QuickStackRowView(
					item: item,
					colors: colors,
					onPause: {
						if let record = item.downloadRecord {
							model.pauseDownload(record.id)
						}
					},
					onResume: {
						if let record = item.downloadRecord {
							model.resumeDownload(record.id)
						}
					},
					onCancel: {
						if let record = item.downloadRecord {
							model.cancelDownload(record.id)
						}
					},
					onOpen: {
						switch item.source {
						case .download(let record):
							model.openDownload(record.id)
						case .localMedia(let media):
							NSWorkspace.shared.open(media.fileURL)
						}
						model.dismissLibraryHoverStack()
					},
					onReveal: {
						switch item.source {
						case .download(let record):
							model.revealDownload(record.id)
						case .localMedia(let media):
							NSWorkspace.shared.activateFileViewerSelecting([media.fileURL])
						}
						model.dismissLibraryHoverStack()
					},
					onDismiss: {
						switch item.source {
						case .download(let record):
							model.dismissStackDownload(record.id)
						case .localMedia(let media):
							model.dismissLocalMediaFromStack(filePath: media.filePath)
						}
					}
				)
			}
		}
		.padding(.horizontal, 10)
		.padding(.top, Self.topGradientPadding)
		.padding(.bottom, Self.bottomBarOverlapHeight + 8)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(
			LinearGradient(
				stops: [
					.init(color: Color(nsColor: scrimBaseColor).opacity(0.0), location: 0.0),
					.init(color: Color(nsColor: scrimBaseColor).opacity(colors.isDark ? 0.78 : 0.74), location: 0.22),
					.init(color: Color(nsColor: scrimBaseColor).opacity(colors.isDark ? 0.96 : 0.94), location: 0.52),
					.init(color: Color(nsColor: scrimBaseColor).opacity(colors.isDark ? 0.98 : 0.97), location: 1.0)
				],
				startPoint: .top,
				endPoint: .bottom
			)
		)
		.onHover { model.libraryHoverStackHoverChanged($0) }
	}
}

private struct QuickStackRowView: View {
	let item: LibraryQuickStackItem
	let colors: BrowserColors
	let onPause: () -> Void
	let onResume: () -> Void
	let onCancel: () -> Void
	let onOpen: () -> Void
	let onReveal: () -> Void
	let onDismiss: () -> Void

	@State private var hovered = false
	@State private var fileExists = false
	@State private var resolvedIcon: NSImage?

	private var dragURL: URL? {
		fileExists ? item.candidateFileURL : nil
	}

	private var canOpenOrDrag: Bool {
		dragURL != nil
	}

	private var subtitle: String {
		if let record = item.downloadRecord {
			return DownloadFormatting.hoverTimestamp(for: record)
		}
		return DownloadFormatting.relativeAge(for: item.timestamp)
	}

	private var fallbackIcon: NSImage {
		resolvedIcon ?? DownloadFileIcon.typeIcon(forFileName: item.fileName)
	}

	private static let visualMediaExtensions: Set<String> = [
		"png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "svg",
		"mp4", "mov", "m4v", "webm", "avi", "mkv"
	]

	private var usesFilledThumbnail: Bool {
		let ext = URL(fileURLWithPath: item.filePath).pathExtension.lowercased()
		return Self.visualMediaExtensions.contains(ext)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(spacing: 11) {
				QuickLookThumbnailView(
					filePath: item.filePath,
					fallbackIcon: fallbackIcon,
					size: SidebarDownloadsStackView.thumbnailSize,
					cornerRadius: SidebarDownloadsStackView.thumbnailCornerRadius,
					fillAspect: usesFilledThumbnail
				)
				.frame(
					width: SidebarDownloadsStackView.thumbnailSize.width,
					height: SidebarDownloadsStackView.thumbnailSize.height
				)
				.overlay(
					RoundedRectangle(cornerRadius: SidebarDownloadsStackView.thumbnailCornerRadius, style: .continuous)
						.strokeBorder(
							usesFilledThumbnail
								? (colors.isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
								: Color.clear,
							lineWidth: 0.5
						)
				)

				VStack(alignment: .leading, spacing: 2) {
					Text(item.fileName)
						.font(.system(size: 13, weight: .medium))
						.foregroundColor(Color(nsColor: colors.text))
						.lineLimit(1)
						.truncationMode(.tail)

					Text(subtitle)
						.font(.system(size: 11.5))
						.foregroundColor(Color(nsColor: colors.secondaryText))
						.lineLimit(1)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
				.onTapGesture {
					if canOpenOrDrag {
						onOpen()
					}
				}

				if item.isInProgress || hovered {
					HStack(spacing: 2) {
						if let record = item.downloadRecord, record.state == .inProgress {
							Button {
								if record.isPaused {
									onResume()
								} else {
									onPause()
								}
							} label: {
								Image(systemName: record.isPaused ? "play.fill" : "pause.fill")
									.font(.system(size: 10))
									.foregroundColor(Color(nsColor: colors.toolbarIcon))
									.frame(width: 20, height: 20)
							}
							.buttonStyle(ArcPressableButtonStyle())
							.help(record.isPaused ? "Resume Download" : "Pause Download")
							.accessibilityLabel(Text(record.isPaused ? "Resume \(record.fileName)" : "Pause \(record.fileName)"))

							Button(action: onCancel) {
								Image(systemName: "xmark")
									.font(.system(size: 9.5, weight: .medium))
									.foregroundColor(Color(nsColor: colors.closeIcon))
									.frame(width: 20, height: 20)
							}
							.buttonStyle(ArcPressableButtonStyle())
							.help("Cancel Download")
							.accessibilityLabel(Text("Cancel \(record.fileName)"))
						} else {
							if canOpenOrDrag {
								Button(action: onReveal) {
									Image(systemName: "folder")
										.font(.system(size: 11))
										.foregroundColor(Color(nsColor: colors.toolbarIcon))
										.frame(width: 20, height: 20)
								}
								.buttonStyle(ArcPressableButtonStyle())
								.help("Reveal in Finder")
								.accessibilityLabel(Text("Reveal \(item.fileName) in Finder"))
							}

							Button(action: onDismiss) {
								Image(systemName: "xmark")
									.font(.system(size: 10, weight: .medium))
									.foregroundColor(Color(nsColor: colors.closeIcon))
									.frame(width: 20, height: 20)
							}
							.buttonStyle(ArcPressableButtonStyle())
							.help("Dismiss")
							.accessibilityLabel(Text("Dismiss \(item.fileName)"))
						}
					}
				}
			}

			if let record = item.downloadRecord, record.state == .inProgress {
				DownloadSlimProgressBar(fraction: record.progressFraction, colors: colors)
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(hovered ? Color(nsColor: colors.hover) : Color.clear)
		)
		.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.modifier(FinderURLDragModifier(url: dragURL))
		.onAppear {
			refreshFileMetadata()
		}
		.onValueChange(of: item.filePath) { _ in
			refreshFileMetadata()
		}
		.onValueChange(of: item.isInProgress) { _ in
			refreshFileMetadata()
		}
	}

	private func refreshFileMetadata() {
		let path = item.filePath
		if let cached = LocalFileMetadataCache.shared.cachedMetadata(forPath: path) {
			fileExists = cached.exists
			resolvedIcon = cached.icon
		}
		LocalFileMetadataCache.shared.resolve(path: path, includeIcon: true) { metadata in
			if item.filePath == path {
				fileExists = metadata.exists
				resolvedIcon = metadata.icon
			}
		}
	}
}

struct SidebarFullDownloadsView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	@Environment(\.colorScheme) private var colorScheme
	@State private var searchQuery = ""
	@State private var isFiltering = false
	@State private var selectedKinds: Set<DownloadKindFilter> = []

	static func groupByDate(
		_ downloads: [DownloadRecord],
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [DownloadDateSection] {
		guard !downloads.isEmpty else { return [] }
		var sections: [DownloadDateSection] = []
		var indexByBucketID: [String: Int] = [:]

		for record in downloads {
			let bucket = LibraryDateBucket.bucket(
				for: record.updatedAt,
				relativeTo: referenceDate,
				calendar: calendar
			)
			if let existingIndex = indexByBucketID[bucket.id] {
				let current = sections[existingIndex]
				var updated = current.downloads
				updated.append(record)
				sections[existingIndex] = DownloadDateSection(
					id: current.id,
					dayStart: current.dayStart,
					title: current.title,
					downloads: updated
				)
			} else {
				indexByBucketID[bucket.id] = sections.count
				sections.append(
					DownloadDateSection(
						id: bucket.id,
						dayStart: bucket.sortKey,
						title: bucket.title,
						downloads: [record]
					)
				)
			}
		}

		return sections
	}

	static func filteredDownloads(
		_ downloads: [DownloadRecord],
		matching query: String,
		kinds: Set<DownloadKindFilter>
	) -> [DownloadRecord] {
		let queryFiltered = SidebarViewModel.filteredDownloads(downloads, matching: query)
		guard !kinds.isEmpty else { return queryFiltered }
		return queryFiltered.filter { record in
			kinds.contains { $0.matches(record) }
		}
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var filteredDownloads: [DownloadRecord] {
		Self.filteredDownloads(model.snapshot.downloads, matching: searchQuery, kinds: selectedKinds)
	}

	private var dateSections: [DownloadDateSection] {
		Self.groupByDate(filteredDownloads)
	}

	private var hasClearableDownloads: Bool {
		model.snapshot.downloads.contains { $0.state != .inProgress }
	}

	private var hasActiveFilters: Bool {
		!selectedKinds.isEmpty
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			LibraryPopoverFilterHeader(
				searchPlaceholder: "Search Downloads…",
				filterTitle: "Filter Downloads",
				filterHelp: "Filter Downloads",
				searchQuery: $searchQuery,
				isFilterPresented: $isFiltering,
				hasActiveFilters: hasActiveFilters,
				embedded: embedded,
				colors: colors
			) {
				VStack(alignment: .leading, spacing: 6) {
					Text("File Type")
						.font(.system(size: LibrarySearchFilterBarMetrics.filterSectionLabelFontSize, weight: .semibold))
						.foregroundColor(secondaryInk)

					ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
						ForEach(DownloadKindFilter.allCases) { kind in
							let isSelected = selectedKinds.contains(kind)
							LibraryFilterChipButton(
								isSelected: isSelected,
								embedded: embedded,
								colors: colors
							) {
								if isSelected {
									selectedKinds.remove(kind)
								} else {
									selectedKinds.insert(kind)
								}
							} label: {
								Text(kind.title)
									.font(.system(size: LibrarySearchFilterBarMetrics.filterChipFontSize, weight: isSelected ? .semibold : .medium))
									.foregroundColor(primaryInk)
							}
						}
					}
				}

				if hasClearableDownloads || hasActiveFilters {
					HStack(spacing: 8) {
						if hasActiveFilters {
							Button("Reset Filters") {
								selectedKinds.removeAll()
							}
							.buttonStyle(ArcPressableButtonStyle())
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(secondaryInk)
						}
						Spacer()
						if hasClearableDownloads {
							Button("Clear Completed") {
								model.clearCompletedDownloads()
								isFiltering = false
							}
							.buttonStyle(ArcPressableButtonStyle())
							.font(.system(size: 11.5, weight: .medium))
							.foregroundColor(secondaryInk)
						}
					}
				}
			}
			.padding(.horizontal, HistoryLayoutMetrics.horizontalInset)
			.padding(.top, HistoryLayoutMetrics.headerTopInset)
			.padding(.bottom, HistoryLayoutMetrics.headerBottomInset)

			if dateSections.isEmpty {
				LibraryEmptyStateView(
					systemImage: "arrow.down.circle",
					title: model.snapshot.downloads.isEmpty ? "Nothing here yet!" : "No matching downloads",
					subtitle: model.snapshot.downloads.isEmpty
						? "Files you download in this profile will appear here."
						: "Try a different search or filter.",
					secondaryInk: secondaryInk
				)
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 220)
				.frame(minHeight: 160)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 2) {
						ForEach(Array(dateSections.enumerated()), id: \.element.id) { sectionIndex, section in
							Text(section.title)
								.font(.system(size: HistoryLayoutMetrics.sectionHeaderFontSize, weight: .semibold))
								.foregroundColor(secondaryInk.opacity(0.9))
								.padding(.horizontal, HistoryLayoutMetrics.sectionHeaderLeadingOffset)
								.padding(
									.top,
									sectionIndex == 0
										? HistoryLayoutMetrics.sectionFirstTopSpacing
										: HistoryLayoutMetrics.sectionTopSpacing
								)
								.padding(.bottom, HistoryLayoutMetrics.sectionBottomSpacing)

							ForEach(section.downloads) { record in
								FullDownloadRowView(
									record: record,
									embedded: embedded,
									colors: colors,
									onPause: { model.pauseDownload(record.id) },
									onResume: { model.resumeDownload(record.id) },
									onCancel: { model.cancelDownload(record.id) },
									onRetry: {
										guard !record.sourceURL.isEmpty else { return }
										model.openHistoryURL(record.sourceURL)
										isPresented = false
									},
									onOpen: {
										model.openDownload(record.id)
										isPresented = false
									},
									onReveal: { model.revealDownload(record.id) },
									onCopyLink: {
										guard !record.sourceURL.isEmpty else { return }
										DefaultClipboard.make().writeString(record.sourceURL)
									},
									onRemove: { model.removeDownload(record.id) }
								)
							}
						}
					}
					.padding(.leading, HistoryLayoutMetrics.rowOuterHorizontalInset)
					.padding(.trailing, HistoryLayoutMetrics.scrollTrailingInset)
					.padding(.top, 2)
					.padding(.bottom, 16)
					.arcOverlayScrollbars()
				}
				.mask(LibraryScrollEdgeFadeMask())
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 260)
				.frame(minHeight: 160)
			}
		}
		.frame(width: embedded ? nil : 340)
		.frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil)
		.id(model.snapshot.activeProfile?.id)
		.onValueChange(of: model.snapshot.activeProfile?.id) { _ in
			searchQuery = ""
			selectedKinds.removeAll()
			isFiltering = false
		}
	}
}

private struct FullDownloadRowView: View {
	let record: DownloadRecord
	let embedded: Bool
	let colors: BrowserColors
	let onPause: () -> Void
	let onResume: () -> Void
	let onCancel: () -> Void
	let onRetry: () -> Void
	let onOpen: () -> Void
	let onReveal: () -> Void
	let onCopyLink: () -> Void
	let onRemove: () -> Void

	@State private var hovered = false
	@State private var fileExists = false
	@State private var metadataLoaded = false
	@State private var resolvedIcon: NSImage?

	private var dragURL: URL? {
		fileExists ? record.completedFileURL : nil
	}

	private var canOpenOrDrag: Bool {
		dragURL != nil
	}

	private var canRetry: Bool {
		(record.state == .failed || record.state == .cancelled) && !record.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	private var isMissingCompletedFile: Bool {
		record.state == .completed && metadataLoaded && !fileExists
	}

	private var fallbackIcon: NSImage {
		resolvedIcon ?? DownloadFileIcon.typeIcon(forFileName: record.fileName)
	}

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 5) {
			HStack(spacing: HistoryLayoutMetrics.rowIconTextSpacing) {
				QuickLookThumbnailView(
					filePath: record.targetPath,
					fallbackIcon: fallbackIcon,
					size: CGSize(width: 32, height: 32),
					cornerRadius: 6,
					fillAspect: false
				)
				.frame(width: 32, height: 32)
				.opacity(isMissingCompletedFile ? 0.52 : 1.0)

				VStack(alignment: .leading, spacing: HistoryLayoutMetrics.rowTitleSubtitleSpacing) {
					Text(record.fileName)
						.font(.system(size: embedded ? HistoryLayoutMetrics.rowTitleFontSize : 12.5, weight: .regular))
						.foregroundColor(isMissingCompletedFile ? secondaryInk : primaryInk)
						.lineLimit(1)
						.truncationMode(.tail)

					Text(DownloadFormatting.librarySubtitle(for: record, fileExists: !isMissingCompletedFile))
						.font(.system(size: embedded ? HistoryLayoutMetrics.rowSubtitleFontSize : 11))
						.foregroundColor(isMissingCompletedFile ? secondaryInk.opacity(0.75) : secondaryInk)
						.lineLimit(1)
						.truncationMode(.tail)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
				.onTapGesture {
					if canOpenOrDrag {
						onOpen()
					}
				}

				if record.state == .inProgress || hovered {
					HStack(spacing: 2) {
						if record.state == .inProgress {
							Button {
								if record.isPaused {
									onResume()
								} else {
									onPause()
								}
							} label: {
								Image(systemName: record.isPaused ? "play.circle" : "pause.circle")
									.font(.system(size: 14))
									.foregroundColor(primaryInk)
									.frame(width: 28, height: 28)
							}
							.buttonStyle(ArcPressableButtonStyle())
							.focusable(false)
							.help(record.isPaused ? "Resume Download" : "Pause Download")
							.accessibilityLabel(Text(record.isPaused ? "Resume \(record.fileName)" : "Pause \(record.fileName)"))

							Button(action: onCancel) {
								Image(systemName: "xmark.circle")
									.font(.system(size: 14))
									.foregroundColor(secondaryInk)
									.frame(width: 28, height: 28)
							}
							.buttonStyle(ArcPressableButtonStyle())
							.focusable(false)
							.help("Cancel Download")
							.accessibilityLabel(Text("Cancel \(record.fileName)"))
						} else {
							if canRetry {
								Button(action: onRetry) {
									Image(systemName: "arrow.clockwise")
										.font(.system(size: 13, weight: .medium))
										.foregroundColor(primaryInk)
										.frame(width: 28, height: 28)
								}
								.buttonStyle(ArcPressableButtonStyle())
								.focusable(false)
								.help("Retry Download")
								.accessibilityLabel(Text("Retry \(record.fileName)"))
							} else if fileExists {
								Button(action: onReveal) {
									Image(systemName: "folder")
										.font(.system(size: 13.5))
										.foregroundColor(secondaryInk)
										.frame(width: 28, height: 28)
								}
								.buttonStyle(ArcPressableButtonStyle())
								.focusable(false)
								.help("Reveal in Finder")
								.accessibilityLabel(Text("Reveal \(record.fileName) in Finder"))
							}

							Button(action: onRemove) {
								Image(systemName: "trash")
									.font(.system(size: 13.5))
									.foregroundColor(secondaryInk)
									.frame(width: 28, height: 28)
							}
							.buttonStyle(ArcPressableButtonStyle())
							.focusable(false)
							.help("Remove Download")
							.accessibilityLabel(Text("Remove \(record.fileName)"))
						}
					}
				}
			}

			if record.state == .inProgress {
				DownloadSlimProgressBar(fraction: record.progressFraction, colors: colors)
			}
		}
		.padding(.horizontal, HistoryLayoutMetrics.rowHorizontalPadding)
		.frame(minHeight: embedded ? HistoryLayoutMetrics.rowHeight : 46)
		.background(
			RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous)
				.fill(hovered ? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)) : Color.clear)
		)
		.contentShape(RoundedRectangle(cornerRadius: HistoryLayoutMetrics.rowCornerRadius, style: .continuous))
		.contextMenu {
			if fileExists {
				Button("Open") { onOpen() }
				Button("Reveal in Finder") { onReveal() }
			}
			if canRetry {
				Button("Retry Download") { onRetry() }
			}
			if !record.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				Button("Copy Download Link") { onCopyLink() }
			}
			Divider()
			Button("Remove") { onRemove() }
		}
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.modifier(FinderURLDragModifier(url: dragURL))
		.onAppear {
			refreshFileMetadata()
		}
		.onValueChange(of: record.targetPath) { _ in
			refreshFileMetadata()
		}
		.onValueChange(of: record.state) { _ in
			refreshFileMetadata()
		}
	}

	private func refreshFileMetadata() {
		let path = record.targetPath
		if let cached = LocalFileMetadataCache.shared.cachedMetadata(forPath: path) {
			fileExists = cached.exists
			resolvedIcon = cached.icon
			metadataLoaded = true
		}
		LocalFileMetadataCache.shared.resolve(path: path, includeIcon: true) { metadata in
			if record.targetPath == path {
				fileExists = metadata.exists
				resolvedIcon = metadata.icon
				metadataLoaded = true
			}
		}
	}
}
