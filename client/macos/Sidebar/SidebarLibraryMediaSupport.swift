import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// MARK: - QuickLook Thumbnail Cache & View

final class QuickLookThumbnailCache {
	static let shared = QuickLookThumbnailCache()

	private let cache: NSCache<NSString, NSImage> = {
		let cache = NSCache<NSString, NSImage>()
		cache.countLimit = 240
		return cache
	}()

	private var inFlightCallbacks: [String: [(NSImage?) -> Void]] = [:]

	func cachedThumbnail(forKey key: String) -> NSImage? {
		cache.object(forKey: key as NSString)
	}

	static func cacheKey(path: String, size: CGSize, scale: CGFloat) -> String {
		let mtime: TimeInterval
		if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
		   let date = attrs[.modificationDate] as? Date {
			mtime = date.timeIntervalSince1970
		} else {
			mtime = 0
		}
		return "\(path)|\(Int(mtime))|\(Int(size.width.rounded()))x\(Int(size.height.rounded()))@\(Int(scale.rounded()))"
	}

	func requestThumbnail(
		forPath path: String,
		size: CGSize,
		scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2.0,
		completion: @escaping (NSImage?) -> Void
	) {
		let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) else {
			completion(nil)
			return
		}
		let key = Self.cacheKey(path: trimmed, size: size, scale: scale)
		if let cached = cache.object(forKey: key as NSString) {
			completion(cached)
			return
		}
		if inFlightCallbacks[key] != nil {
			inFlightCallbacks[key]?.append(completion)
			return
		}
		inFlightCallbacks[key] = [completion]

		let url = URL(fileURLWithPath: trimmed)
		let request = QLThumbnailGenerator.Request(
			fileAt: url,
			size: size,
			scale: max(1.0, scale),
			representationTypes: .thumbnail
		)
		QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
			let image = representation?.nsImage
			DispatchQueue.main.async {
				guard let self else { return }
				if let image {
					self.cache.setObject(image, forKey: key as NSString)
				}
				let callbacks = self.inFlightCallbacks.removeValue(forKey: key) ?? []
				for callback in callbacks {
					callback(image)
				}
			}
		}
	}
}

struct QuickLookThumbnailView: View {
	let filePath: String
	let fallbackIcon: NSImage
	var size: CGSize = CGSize(width: 32, height: 32)
	var cornerRadius: CGFloat = 6
	var fillAspect: Bool = false

	@State private var thumbnail: NSImage?
	@State private var loadedPath: String = ""

	var body: some View {
		Group {
			if let thumbnail {
				if fillAspect {
					Image(nsImage: thumbnail)
						.renderingMode(.original)
						.resizable()
						.interpolation(.high)
						.scaledToFill()
						.frame(width: size.width, height: size.height)
						.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
				} else {
					Image(nsImage: thumbnail)
						.renderingMode(.original)
						.resizable()
						.interpolation(.high)
						.scaledToFit()
						.frame(width: size.width, height: size.height)
						.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
				}
			} else {
				Image(nsImage: fallbackIcon)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.frame(width: size.width, height: size.height)
			}
		}
		.accessibilityHidden(true)
		.onAppear {
			loadIfNeeded()
		}
		.onValueChange(of: filePath) { _ in
			loadIfNeeded()
		}
	}

	private func loadIfNeeded() {
		let trimmed = filePath.trimmingCharacters(in: .whitespacesAndNewlines)
		guard loadedPath != trimmed else { return }
		loadedPath = trimmed
		thumbnail = nil
		guard !trimmed.isEmpty else { return }
		let scale = NSScreen.main?.backingScaleFactor ?? 2.0
		let requestSize = CGSize(width: max(32, size.width), height: max(32, size.height))
		let key = QuickLookThumbnailCache.cacheKey(path: trimmed, size: requestSize, scale: scale)
		if let cached = QuickLookThumbnailCache.shared.cachedThumbnail(forKey: key) {
			thumbnail = cached
			return
		}
		QuickLookThumbnailCache.shared.requestThumbnail(forPath: trimmed, size: requestSize, scale: scale) { image in
			if loadedPath == trimmed {
				thumbnail = image
			}
		}
	}
}

// MARK: - Local Media & Library Quick Stack Models

enum LocalMediaKind: String, CaseIterable, Identifiable, Equatable, Sendable {
	case screenshot
	case image
	case video

	var id: String { rawValue }

	var title: String {
		switch self {
		case .screenshot: return "Screenshots"
		case .image: return "Images"
		case .video: return "Videos"
		}
	}

	var singularLabel: String {
		switch self {
		case .screenshot: return "Screenshot"
		case .image: return "Image"
		case .video: return "Movie"
		}
	}
}

struct LocalMediaItem: Identifiable, Equatable, Sendable {
	let id: String
	let fileName: String
	let filePath: String
	let kind: LocalMediaKind
	let modifiedAt: Date

	var fileURL: URL {
		URL(fileURLWithPath: filePath)
	}
}

struct LibraryQuickStackItem: Identifiable, Equatable, Sendable {
	enum Source: Equatable, Sendable {
		case download(DownloadRecord)
		case localMedia(LocalMediaItem)
	}

	let id: String
	let fileName: String
	let filePath: String
	let timestamp: Date
	let isInProgress: Bool
	let source: Source

	var finderDragURL: URL? {
		switch source {
		case .download(let record):
			return record.finderDragURL
		case .localMedia(let media):
			guard FileManager.default.fileExists(atPath: media.filePath) else { return nil }
			return media.fileURL
		}
	}

	var downloadRecord: DownloadRecord? {
		if case .download(let record) = source {
			return record
		}
		return nil
	}

	static func combineForQuickStack(
		downloads: [DownloadRecord],
		desktopMedia: [LocalMediaItem],
		dismissedPaths: Set<String> = [],
		limit: Int = 4
	) -> [LibraryQuickStackItem] {
		var items: [LibraryQuickStackItem] = []
		var seenPaths: Set<String> = []

		for record in downloads {
			let normalized = normalizedPath(record.targetPath)
			if !normalized.isEmpty {
				seenPaths.insert(normalized)
			}
			items.append(
				LibraryQuickStackItem(
					id: "download:\(record.id.uuidString)",
					fileName: record.fileName,
					filePath: record.targetPath,
					timestamp: record.updatedAt,
					isInProgress: record.state == .inProgress,
					source: .download(record)
				)
			)
		}

		for media in desktopMedia {
			let normalized = normalizedPath(media.filePath)
			if !normalized.isEmpty && (seenPaths.contains(normalized) || dismissedPaths.contains(normalized)) {
				continue
			}
			if !normalized.isEmpty {
				seenPaths.insert(normalized)
			}
			items.append(
				LibraryQuickStackItem(
					id: "media:\(media.id)",
					fileName: media.fileName,
					filePath: media.filePath,
					timestamp: media.modifiedAt,
					isInProgress: false,
					source: .localMedia(media)
				)
			)
		}

		let inProgress = items.filter(\.isInProgress).sorted { $0.timestamp > $1.timestamp }
		let completed = items.filter { !$0.isInProgress }.sorted { $0.timestamp > $1.timestamp }
		let newestFirst = Array((inProgress + completed).prefix(max(0, limit)))

		// Arc displays the quick stack oldest-at-top and newest-at-bottom closest to the Library icon.
		return newestFirst.reversed()
	}

	private static func normalizedPath(_ path: String) -> String {
		let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }
		return (trimmed as NSString).standardizingPath
	}
}

enum LocalMediaScanner {
	private static let imageExtensions: Set<String> = [
		"png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp"
	]
	private static let videoExtensions: Set<String> = [
		"mov", "mp4", "m4v", "webm"
	]

	static func classifyMediaKind(fileName: String, pathExtension ext: String) -> LocalMediaKind? {
		let loweredExt = ext.lowercased()
		if videoExtensions.contains(loweredExt) {
			return .video
		}
		guard imageExtensions.contains(loweredExt) else { return nil }
		let loweredName = fileName.lowercased()
		if loweredName.hasPrefix("screenshot ")
			|| loweredName.hasPrefix("screen shot ")
			|| loweredName.contains("screenshot")
			|| loweredName.hasPrefix("cleanshot") {
			return .screenshot
		}
		return .image
	}

	static func scanDirectories(
		_ directories: [URL],
		limit: Int = 80,
		fileManager: FileManager = .default
	) -> [LocalMediaItem] {
		let keys: Set<URLResourceKey> = [
			.isRegularFileKey,
			.isHiddenKey,
			.contentModificationDateKey,
			.creationDateKey
		]
		var results: [LocalMediaItem] = []
		var seenPaths: Set<String> = []

		for directory in directories {
			guard let entries = try? fileManager.contentsOfDirectory(
				at: directory,
				includingPropertiesForKeys: Array(keys),
				options: [.skipsHiddenFiles, .skipsPackageDescendants]
			) else {
				continue
			}
			for url in entries {
				guard let values = try? url.resourceValues(forKeys: keys),
				      values.isRegularFile == true else {
					continue
				}
				let fileName = url.lastPathComponent
				guard let kind = classifyMediaKind(fileName: fileName, pathExtension: url.pathExtension) else {
					continue
				}
				let standardPath = (url.path as NSString).standardizingPath
				guard seenPaths.insert(standardPath).inserted else { continue }
				let modifiedAt = values.contentModificationDate ?? values.creationDate ?? Date.distantPast
				results.append(
					LocalMediaItem(
						id: standardPath,
						fileName: fileName,
						filePath: standardPath,
						kind: kind,
						modifiedAt: modifiedAt
					)
				)
			}
		}

		results.sort { lhs, rhs in
			if lhs.modifiedAt != rhs.modifiedAt {
				return lhs.modifiedAt > rhs.modifiedAt
			}
			return lhs.fileName.localizedCaseInsensitiveCompare(rhs.fileName) == .orderedAscending
		}
		return Array(results.prefix(max(0, limit)))
	}

	static func defaultDesktopDirectory(fileManager: FileManager = .default) -> URL? {
		fileManager.urls(for: .desktopDirectory, in: .userDomainMask).first
	}

	static func defaultDownloadsDirectory(fileManager: FileManager = .default) -> URL? {
		fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first
	}

	static func scanAsync(
		includeDownloadsDirectory: Bool,
		limit: Int = 60,
		completion: @escaping ([LocalMediaItem]) -> Void
	) {
		var directories: [URL] = []
		if let desktop = defaultDesktopDirectory() {
			directories.append(desktop)
		}
		if includeDownloadsDirectory, let downloads = defaultDownloadsDirectory() {
			directories.append(downloads)
		}
		DispatchQueue.global(qos: .userInitiated).async {
			let items = scanDirectories(directories, limit: limit)
			DispatchQueue.main.async {
				completion(items)
			}
		}
	}
}

// MARK: - Wrapping Flow Layout for Filter Chips

struct ArcWrapLayout: Layout {
	var horizontalSpacing: CGFloat = 6
	var verticalSpacing: CGFloat = 6

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let maxWidth = proposal.width ?? .greatestFiniteMagnitude
		var currentX: CGFloat = 0
		var currentY: CGFloat = 0
		var lineHeight: CGFloat = 0
		var totalWidth: CGFloat = 0

		for subview in subviews {
			let size = subview.sizeThatFits(.unspecified)
			if currentX > 0 && currentX + size.width > maxWidth {
				currentX = 0
				currentY += lineHeight + verticalSpacing
				lineHeight = 0
			}
			totalWidth = max(totalWidth, currentX + size.width)
			lineHeight = max(lineHeight, size.height)
			currentX += size.width + horizontalSpacing
		}

		return CGSize(width: min(maxWidth, totalWidth), height: currentY + lineHeight)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		var currentX = bounds.minX
		var currentY = bounds.minY
		var lineHeight: CGFloat = 0

		for subview in subviews {
			let size = subview.sizeThatFits(.unspecified)
			if currentX > bounds.minX && currentX + size.width > bounds.maxX {
				currentX = bounds.minX
				currentY += lineHeight + verticalSpacing
				lineHeight = 0
			}
			subview.place(
				at: CGPoint(x: currentX, y: currentY),
				proposal: ProposedViewSize(size)
			)
			lineHeight = max(lineHeight, size.height)
			currentX += size.width + horizontalSpacing
		}
	}
}

// MARK: - Library Media Tab

struct MediaDateSection: Identifiable, Equatable {
	let id: String
	let title: String
	let items: [LocalMediaItem]
}

struct SidebarMediaView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	@Environment(\.colorScheme) private var colorScheme
	@State private var searchQuery = ""
	@State private var isFiltering = false
	@State private var selectedKinds: Set<LocalMediaKind> = []

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var primaryInk: Color { Color(nsColor: colors.text) }
	private var secondaryInk: Color { Color(nsColor: colors.secondaryText) }

	private var filteredItems: [LocalMediaItem] {
		let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
		return model.libraryMediaItems.filter { item in
			if !selectedKinds.isEmpty && !selectedKinds.contains(item.kind) {
				return false
			}
			if !trimmed.isEmpty {
				return item.fileName.localizedCaseInsensitiveContains(trimmed)
			}
			return true
		}
	}

	private var dateSections: [MediaDateSection] {
		Self.groupByRelativeDate(filteredItems)
	}

	static func groupByRelativeDate(
		_ items: [LocalMediaItem],
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [MediaDateSection] {
		guard !items.isEmpty else { return [] }
		var sections: [MediaDateSection] = []
		var indexByKey: [String: Int] = [:]

		for item in items {
			let bucket = LibraryDateBucket.bucket(for: item.modifiedAt, relativeTo: referenceDate, calendar: calendar)
			if let existing = indexByKey[bucket.id] {
				var updated = sections[existing].items
				updated.append(item)
				sections[existing] = MediaDateSection(id: bucket.id, title: bucket.title, items: updated)
			} else {
				indexByKey[bucket.id] = sections.count
				sections.append(MediaDateSection(id: bucket.id, title: bucket.title, items: [item]))
			}
		}
		return sections
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			if isFiltering {
				VStack(alignment: .leading, spacing: 12) {
					HStack {
						Text("Filter Media")
							.font(.system(size: 14, weight: .semibold))
							.foregroundColor(primaryInk)
						Spacer()
						Button("Done") {
							isFiltering = false
						}
						.buttonStyle(.plain)
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(primaryInk)
						.padding(.horizontal, 12)
						.padding(.vertical, 6)
						.background(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.fill(Color(nsColor: colors.hover))
						)
					}

					VStack(alignment: .leading, spacing: 6) {
						Text("Media Type")
							.font(.system(size: 11.5, weight: .semibold))
							.foregroundColor(secondaryInk)

						ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
							ForEach(LocalMediaKind.allCases) { kind in
								let isSelected = selectedKinds.contains(kind)
								Button {
									if isSelected {
										selectedKinds.remove(kind)
									} else {
										selectedKinds.insert(kind)
									}
								} label: {
									Text(kind.title)
										.font(.system(size: 12, weight: isSelected ? .semibold : .medium))
										.foregroundColor(primaryInk)
										.padding(.horizontal, 10)
										.padding(.vertical, 6)
										.background(
											RoundedRectangle(cornerRadius: 8, style: .continuous)
												.fill(Color(nsColor: isSelected ? colors.selected : colors.hover))
										)
								}
								.buttonStyle(.plain)
								.focusable(false)
							}
						}
					}
				}
			} else {
				HStack(spacing: 8) {
					HStack(spacing: 6) {
						Image(systemName: "magnifyingglass")
							.font(.system(size: 12))
							.foregroundColor(secondaryInk)
						TextField("Search Media…", text: $searchQuery)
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
							.fill(Color(nsColor: colors.location))
					)

					Button {
						isFiltering = true
					} label: {
						HStack(spacing: 5) {
							Image(systemName: "line.3.horizontal.decrease.circle")
								.font(.system(size: 12.5, weight: .medium))
							Text("Filter")
								.font(.system(size: 12.5, weight: .medium))
						}
						.foregroundColor(selectedKinds.isEmpty ? primaryInk : primaryInk)
						.padding(.horizontal, 10)
						.padding(.vertical, 7)
						.background(
							RoundedRectangle(cornerRadius: 9, style: .continuous)
								.fill(Color(nsColor: selectedKinds.isEmpty ? colors.hover : colors.selected))
						)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help("Filter Media")
				}
			}

			if dateSections.isEmpty {
				VStack(spacing: 8) {
					Image(systemName: "photo.on.rectangle.angled")
						.font(.system(size: 24))
						.foregroundColor(secondaryInk.opacity(0.75))
					Text(model.libraryMediaItems.isEmpty ? "No Recent Media" : "No Matching Media")
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(secondaryInk)
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 8) {
						ForEach(Array(dateSections.enumerated()), id: \.element.id) { index, section in
							Text(section.title)
								.font(.system(size: 11.5, weight: .semibold))
								.foregroundColor(secondaryInk)
								.padding(.horizontal, 4)
								.padding(.top, index == 0 ? 2 : 10)

							let columns = [
								GridItem(.flexible(minimum: 80), spacing: 8),
								GridItem(.flexible(minimum: 80), spacing: 8)
							]
							LazyVGrid(columns: columns, spacing: 8) {
								ForEach(section.items) { item in
									MediaGridTileView(
										item: item,
										colors: colors,
										onOpen: {
											NSWorkspace.shared.open(item.fileURL)
											isPresented = false
										},
										onReveal: {
											NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
										}
									)
								}
							}
						}
					}
					.padding(.bottom, 10)
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			}
		}
		.padding(12)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.onAppear {
			model.refreshLocalMedia(includeDownloadsDirectory: true)
		}
	}
}

private struct MediaGridTileView: View {
	let item: LocalMediaItem
	let colors: BrowserColors
	let onOpen: () -> Void
	let onReveal: () -> Void

	@State private var hovered = false

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			ZStack(alignment: .topTrailing) {
				QuickLookThumbnailView(
					filePath: item.filePath,
					fallbackIcon: NSWorkspace.shared.icon(forFile: item.filePath),
					size: CGSize(width: 110, height: 76),
					cornerRadius: 8,
					fillAspect: true
				)
				.frame(maxWidth: .infinity)
				.frame(height: 76)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(Color(nsColor: colors.hover))
				)
				.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

				if hovered {
					Button(action: onReveal) {
						Image(systemName: "folder")
							.font(.system(size: 10.5, weight: .medium))
							.foregroundColor(.white)
							.frame(width: 22, height: 22)
							.background(
								Circle()
									.fill(Color.black.opacity(0.62))
							)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.padding(5)
					.help("Reveal in Finder")
				}
			}

			Text(item.fileName)
				.font(.system(size: 11, weight: .medium))
				.foregroundColor(Color(nsColor: colors.text))
				.lineLimit(1)
				.truncationMode(.tail)
		}
		.padding(4)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(hovered ? Color(nsColor: colors.hover) : Color.clear)
		)
		.contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
		.onTapGesture {
			onOpen()
		}
		.onHover { hovered = $0 }
		.onDrag {
			NSItemProvider(contentsOf: item.fileURL) ?? NSItemProvider()
		}
	}
}

// MARK: - Relative Date Bucketing

enum LibraryDateBucket {
	struct Bucket: Equatable {
		let id: String
		let title: String
		let sortKey: Date
	}

	static func bucket(
		for date: Date,
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> Bucket {
		let refStart = calendar.startOfDay(for: referenceDate)
		let targetStart = calendar.startOfDay(for: date)
		let days = calendar.dateComponents([.day], from: targetStart, to: refStart).day ?? 0

		if days <= 0 {
			return Bucket(id: "today", title: "Today", sortKey: refStart)
		}
		if days == 1 {
			return Bucket(id: "yesterday", title: "Yesterday", sortKey: targetStart)
		}
		if days < 7 {
			return Bucket(id: "days:\(days)", title: "\(days) days ago", sortKey: targetStart)
		}
		if days < 30 {
			let weeks = max(1, days / 7)
			let title = weeks == 1 ? "1 week ago" : "\(weeks) weeks ago"
			return Bucket(id: "weeks:\(weeks)", title: title, sortKey: targetStart)
		}
		if days < 365 {
			let months = max(1, days / 30)
			let title = months == 1 ? "1 month ago" : "\(months) months ago"
			return Bucket(id: "months:\(months)", title: title, sortKey: targetStart)
		}
		let years = max(1, days / 365)
		let title = years == 1 ? "1 year ago" : "\(years) years ago"
		return Bucket(id: "years:\(years)", title: title, sortKey: targetStart)
	}
}
