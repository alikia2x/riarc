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

	static func librarySubtitle(for record: DownloadRecord) -> String {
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
			let kind = fileKindLabel(for: record)
			if let domain = sourceDomain(for: record.sourceURL) {
				let normalizedKind = (kind == "Zip Archive") ? "Archive" : kind
				return "\(normalizedKind) from \(domain)"
			}
			return kind
		}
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
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hasAppeared = false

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
		colors.isDark
			? NSColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1.0)
			: NSColor(srgbRed: 0.96, green: 0.96, blue: 0.98, alpha: 1.0)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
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
						withAnimation(ArcMotion.swiftUISpring(response: 0.22, reduceMotion: reduceMotion)) {
							switch item.source {
							case .download(let record):
								model.dismissStackDownload(record.id)
							case .localMedia(let media):
								model.dismissLocalMediaFromStack(filePath: media.filePath)
							}
						}
					}
				)
				.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
			}
		}
		.padding(.horizontal, 8)
		.padding(.top, 26)
		.padding(.bottom, 6)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(
			LinearGradient(
				stops: [
					.init(color: Color(nsColor: scrimBaseColor).opacity(0.0), location: 0.0),
					.init(color: Color(nsColor: scrimBaseColor).opacity(colors.isDark ? 0.82 : 0.78), location: 0.16),
					.init(color: Color(nsColor: scrimBaseColor).opacity(colors.isDark ? 0.96 : 0.94), location: 1.0)
				],
				startPoint: .top,
				endPoint: .bottom
			)
		)
		.scaleEffect(hasAppeared || reduceMotion || ArcMotion.shouldReduceMotion ? 1.0 : 0.98, anchor: .bottom)
		.offset(y: hasAppeared || reduceMotion || ArcMotion.shouldReduceMotion ? 0 : 10)
		.opacity(hasAppeared || reduceMotion || ArcMotion.shouldReduceMotion ? 1.0 : 0.0)
		.onAppear {
			if reduceMotion || ArcMotion.shouldReduceMotion {
				hasAppeared = true
			} else {
				withAnimation(ArcMotion.swiftUISpring(response: 0.22, reduceMotion: reduceMotion)) {
					hasAppeared = true
				}
			}
		}
		.onDisappear {
			hasAppeared = false
		}
		.onHover { model.libraryHoverStackHoverChanged($0) }
		.animation(ArcMotion.swiftUISpring(response: 0.22, reduceMotion: reduceMotion), value: stackItems.map(\.id))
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

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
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

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(spacing: 10) {
				QuickLookThumbnailView(
					filePath: item.filePath,
					fallbackIcon: fallbackIcon,
					size: CGSize(width: 34, height: 30),
					cornerRadius: 6,
					fillAspect: false
				)
				.frame(width: 34, height: 30)

				VStack(alignment: .leading, spacing: 1.5) {
					Text(item.fileName)
						.font(.system(size: 12.5, weight: .regular))
						.foregroundColor(Color(nsColor: colors.text))
						.lineLimit(1)
						.truncationMode(.tail)

					Text(subtitle)
						.font(.system(size: 11))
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
							.buttonStyle(.plain)
							.help(record.isPaused ? "Resume Download" : "Pause Download")
							.accessibilityLabel(Text(record.isPaused ? "Resume \(record.fileName)" : "Pause \(record.fileName)"))

							Button(action: onCancel) {
								Image(systemName: "xmark")
									.font(.system(size: 9.5, weight: .medium))
									.foregroundColor(Color(nsColor: colors.closeIcon))
									.frame(width: 20, height: 20)
							}
							.buttonStyle(.plain)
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
								.buttonStyle(.plain)
								.help("Reveal in Finder")
								.accessibilityLabel(Text("Reveal \(item.fileName) in Finder"))
							}

							Button(action: onDismiss) {
								Image(systemName: "xmark")
									.font(.system(size: 10, weight: .medium))
									.foregroundColor(Color(nsColor: colors.closeIcon))
									.frame(width: 20, height: 20)
							}
							.buttonStyle(.plain)
							.help("Dismiss")
							.accessibilityLabel(Text("Dismiss \(item.fileName)"))
						}
					}
				}
			}

			if let record = item.downloadRecord, record.state == .inProgress {
				if let fraction = record.progressFraction {
					ProgressView(value: fraction, total: 1.0)
						.progressViewStyle(.linear)
						.controlSize(.mini)
				} else {
					ProgressView()
						.progressViewStyle(.linear)
						.controlSize(.mini)
				}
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
		.animation(ArcMotion.swiftUIQuickSpring(reduceMotion: reduceMotion), value: hovered)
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
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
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
		VStack(alignment: .leading, spacing: 10) {
			if isFiltering {
				VStack(alignment: .leading, spacing: 12) {
					HStack {
						Text("Filter Downloads")
							.font(.system(size: 14, weight: .semibold))
							.foregroundColor(primaryInk)

						Spacer()

						Button("Done") {
							withAnimation(ArcMotion.swiftUISpring(response: 0.22, reduceMotion: reduceMotion)) {
								isFiltering = false
							}
						}
						.buttonStyle(.plain)
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(primaryInk)
						.padding(.horizontal, 12)
						.padding(.vertical, 6)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.08))
						)
					}

					VStack(alignment: .leading, spacing: 6) {
						Text("File Type")
							.font(.system(size: 11.5, weight: .semibold))
							.foregroundColor(secondaryInk)

						ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
							ForEach(DownloadKindFilter.allCases) { kind in
								let isSelected = selectedKinds.contains(kind)
								Button {
									withAnimation(ArcMotion.swiftUIQuickSpring(reduceMotion: reduceMotion)) {
										if isSelected {
											selectedKinds.remove(kind)
										} else {
											selectedKinds.insert(kind)
										}
									}
								} label: {
									Text(kind.title)
										.font(.system(size: 12, weight: isSelected ? .semibold : .medium))
										.foregroundColor(primaryInk)
										.padding(.horizontal, 10)
										.padding(.vertical, 6)
										.background(
											RoundedRectangle(cornerRadius: 8, style: .continuous)
												.fill(
													isSelected
														? (embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.22))
														: (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
												)
										)
								}
								.buttonStyle(.plain)
								.focusable(false)
							}
						}
					}

					if hasClearableDownloads || hasActiveFilters {
						HStack(spacing: 8) {
							if hasActiveFilters {
								Button("Reset Filters") {
									selectedKinds.removeAll()
								}
								.buttonStyle(.plain)
								.font(.system(size: 11.5, weight: .medium))
								.foregroundColor(secondaryInk)
							}
							Spacer()
							if hasClearableDownloads {
								Button("Clear Completed") {
									model.clearCompletedDownloads()
								}
								.buttonStyle(.plain)
								.font(.system(size: 11.5, weight: .medium))
								.foregroundColor(secondaryInk)
							}
						}
					}
				}
				.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
			} else {
				HStack(spacing: 8) {
					HStack(spacing: 6) {
						Image(systemName: "magnifyingglass")
							.font(.system(size: 12))
							.foregroundColor(secondaryInk)
						TextField("Search Downloads…", text: $searchQuery)
							.textFieldStyle(.plain)
							.font(.system(size: 12.5))
							.foregroundColor(primaryInk)
						if !searchQuery.isEmpty {
							Button {
								searchQuery = ""
							} label: {
								Image(systemName: "xmark.circle.fill")
									.font(.system(size: 11.5))
									.foregroundColor(secondaryInk)
							}
							.buttonStyle(.plain)
							.accessibilityLabel(Text("Clear Search"))
						}
					}
					.padding(.horizontal, 9)
					.padding(.vertical, 7)
					.background(
						RoundedRectangle(cornerRadius: 9, style: .continuous)
							.fill(embedded ? Color(nsColor: colors.location) : Color(nsColor: .controlBackgroundColor))
					)
					.sidebarSurfaceColorScheme(isDark: colors.isDark, when: embedded)

					Button {
						withAnimation(ArcMotion.swiftUISpring(response: 0.22, reduceMotion: reduceMotion)) {
							isFiltering = true
						}
					} label: {
						HStack(spacing: 5) {
							Image(systemName: "line.3.horizontal.decrease.circle")
								.font(.system(size: 12.5, weight: .medium))
							Text("Filter")
								.font(.system(size: 12.5, weight: .medium))
						}
						.foregroundColor(primaryInk)
						.padding(.horizontal, 10)
						.padding(.vertical, 7)
						.background(
							RoundedRectangle(cornerRadius: 9, style: .continuous)
								.fill(
									hasActiveFilters
										? (embedded ? Color(nsColor: colors.selected) : Color.accentColor.opacity(0.22))
										: (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06))
								)
						)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Filter Downloads")
				}
				.transition(reduceMotion ? .identity : .opacity)
			}

			if dateSections.isEmpty {
				VStack(spacing: 8) {
					Image(systemName: "arrow.down.circle")
						.font(.system(size: 24))
						.foregroundColor(secondaryInk.opacity(0.75))
					Text(model.snapshot.downloads.isEmpty ? "No Downloads Yet" : "No Matching Downloads")
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(secondaryInk)
				}
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 220)
				.frame(minHeight: 160)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 2) {
						ForEach(Array(dateSections.enumerated()), id: \.element.id) { sectionIndex, section in
							Text(section.title)
								.font(.system(size: 11.5, weight: .semibold))
								.foregroundColor(secondaryInk)
								.padding(.horizontal, 6)
								.padding(.top, sectionIndex == 0 ? 2 : 12)
								.padding(.bottom, 4)

							ForEach(section.downloads) { record in
								FullDownloadRowView(
									record: record,
									embedded: embedded,
									colors: colors,
									onPause: { model.pauseDownload(record.id) },
									onResume: { model.resumeDownload(record.id) },
									onCancel: { model.cancelDownload(record.id) },
									onOpen: {
										model.openDownload(record.id)
										isPresented = false
									},
									onReveal: { model.revealDownload(record.id) },
									onRemove: { model.removeDownload(record.id) }
								)
							}
						}
					}
					.padding(.bottom, 8)
				}
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 260)
				.frame(minHeight: 160)
			}
		}
		.padding(12)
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
	let onOpen: () -> Void
	let onReveal: () -> Void
	let onRemove: () -> Void

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovered = false
	@State private var fileExists = false
	@State private var resolvedIcon: NSImage?

	private var dragURL: URL? {
		fileExists ? record.completedFileURL : nil
	}

	private var canOpenOrDrag: Bool {
		dragURL != nil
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
			HStack(spacing: 10) {
				QuickLookThumbnailView(
					filePath: record.targetPath,
					fallbackIcon: fallbackIcon,
					size: CGSize(width: 30, height: 30),
					cornerRadius: 5,
					fillAspect: false
				)
				.frame(width: 30, height: 30)

				VStack(alignment: .leading, spacing: 2) {
					Text(record.fileName)
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(primaryInk)
						.lineLimit(1)
						.truncationMode(.tail)

					Text(DownloadFormatting.librarySubtitle(for: record))
						.font(.system(size: 11))
						.foregroundColor(secondaryInk)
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
					HStack(spacing: 4) {
						if record.state == .inProgress {
							Button {
								if record.isPaused {
									onResume()
								} else {
									onPause()
								}
							} label: {
								Image(systemName: record.isPaused ? "play.circle" : "pause.circle")
									.font(.system(size: 13))
									.foregroundColor(primaryInk)
							}
							.buttonStyle(.borderless)
							.help(record.isPaused ? "Resume Download" : "Pause Download")
							.accessibilityLabel(Text(record.isPaused ? "Resume \(record.fileName)" : "Pause \(record.fileName)"))

							Button(action: onCancel) {
								Image(systemName: "xmark.circle")
									.font(.system(size: 13))
									.foregroundColor(secondaryInk)
							}
							.buttonStyle(.borderless)
							.help("Cancel Download")
							.accessibilityLabel(Text("Cancel \(record.fileName)"))
						} else {
							if fileExists {
								Button(action: onReveal) {
									Image(systemName: "folder")
										.font(.system(size: 12.5))
										.foregroundColor(secondaryInk)
										.frame(width: 22, height: 22)
								}
								.buttonStyle(.plain)
								.help("Reveal in Finder")
								.accessibilityLabel(Text("Reveal \(record.fileName) in Finder"))
							}

							Button(action: onRemove) {
								Image(systemName: "trash")
									.font(.system(size: 12.5))
									.foregroundColor(secondaryInk)
									.frame(width: 22, height: 22)
							}
							.buttonStyle(.plain)
							.help("Remove Download")
							.accessibilityLabel(Text("Remove \(record.fileName)"))
						}
					}
				}
			}

			if record.state == .inProgress {
				if let fraction = record.progressFraction {
					ProgressView(value: fraction, total: 1.0)
						.progressViewStyle(.linear)
						.controlSize(.mini)
				} else {
					ProgressView()
						.progressViewStyle(.linear)
						.controlSize(.mini)
				}
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(hovered ? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)) : Color.clear)
		)
		.contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
		.onHover { hovered = $0 }
		.animation(ArcMotion.swiftUIQuickSpring(reduceMotion: reduceMotion), value: hovered)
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
		}
		LocalFileMetadataCache.shared.resolve(path: path, includeIcon: true) { metadata in
			if record.targetPath == path {
				fileExists = metadata.exists
				resolvedIcon = metadata.icon
			}
		}
	}
}
