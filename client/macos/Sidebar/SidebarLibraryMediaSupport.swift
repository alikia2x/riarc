import AppKit
import QuickLookThumbnailing
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Async Local File Metadata & Icon Cache

struct CachedLocalFileMetadata {
	let exists: Bool
	let modificationTimestamp: TimeInterval
	let icon: NSImage?
	let fetchedAt: Date
}

final class LocalFileMetadataCache {
	static let shared = LocalFileMetadataCache()
	static let defaultMaxEntries = 256

	private static let freshnessTTL: TimeInterval = 5.0
	private let maxEntries: Int
	private let queue: DispatchQueue
	private let lock = NSLock()
	private struct InFlightRequest {
		var includeIcon: Bool
		var callbacks: [(CachedLocalFileMetadata) -> Void]
	}

	private var entries: [String: CachedLocalFileMetadata] = [:]
	private var accessOrder: [String] = []
	private var inFlightRequests: [String: InFlightRequest] = [:]
	private var generation: UInt64 = 0

	init(
		maxEntries: Int = LocalFileMetadataCache.defaultMaxEntries,
		queue: DispatchQueue = DispatchQueue(label: "com.riarc.local-file-metadata", qos: .userInitiated)
	) {
		self.maxEntries = max(1, maxEntries)
		self.queue = queue
	}

	var entryCount: Int {
		lock.lock()
		defer { lock.unlock() }
		return entries.count
	}

	func removeAll() {
		lock.lock()
		generation &+= 1
		entries.removeAll()
		accessOrder.removeAll()
		inFlightRequests.removeAll()
		lock.unlock()
	}

	private func recordAccessLocked(_ key: String) {
		if let idx = accessOrder.firstIndex(of: key) {
			accessOrder.remove(at: idx)
		}
		accessOrder.append(key)
	}

	private func storeLocked(_ metadata: CachedLocalFileMetadata, forPath key: String) {
		entries[key] = metadata
		recordAccessLocked(key)
		while entries.count > maxEntries, !accessOrder.isEmpty {
			let evicted = accessOrder.removeFirst()
			entries.removeValue(forKey: evicted)
		}
	}

	static func normalizedPath(_ rawPath: String) -> String {
		let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }
		return (trimmed as NSString).standardizingPath
	}

	func cachedMetadata(forPath rawPath: String) -> CachedLocalFileMetadata? {
		let path = Self.normalizedPath(rawPath)
		guard !path.isEmpty else { return nil }
		lock.lock()
		defer { lock.unlock() }
		guard let value = entries[path] else { return nil }
		recordAccessLocked(path)
		return value
	}

	func cachedIcon(forPath rawPath: String) -> NSImage? {
		cachedMetadata(forPath: rawPath)?.icon
	}

	func invalidate(path rawPath: String) {
		let path = Self.normalizedPath(rawPath)
		guard !path.isEmpty else { return }
		lock.lock()
		entries.removeValue(forKey: path)
		accessOrder.removeAll { $0 == path }
		lock.unlock()
	}

	func resolve(
		path rawPath: String,
		includeIcon: Bool = true,
		forceRefresh: Bool = false,
		completion: @escaping (CachedLocalFileMetadata) -> Void
	) {
		let path = Self.normalizedPath(rawPath)
		guard !path.isEmpty else {
			let empty = CachedLocalFileMetadata(
				exists: false,
				modificationTimestamp: 0,
				icon: nil,
				fetchedAt: Date()
			)
			DispatchQueue.main.async {
				completion(empty)
			}
			return
		}

		lock.lock()
		if !forceRefresh,
		   let cached = entries[path],
		   Date().timeIntervalSince(cached.fetchedAt) < Self.freshnessTTL,
		   (!includeIcon || !cached.exists || cached.icon != nil) {
			recordAccessLocked(path)
			lock.unlock()
			DispatchQueue.main.async {
				completion(cached)
			}
			return
		}
		if var existing = inFlightRequests[path] {
			existing.includeIcon = existing.includeIcon || includeIcon
			existing.callbacks.append(completion)
			inFlightRequests[path] = existing
			lock.unlock()
			return
		}
		let requestGeneration = generation
		inFlightRequests[path] = InFlightRequest(includeIcon: includeIcon, callbacks: [completion])
		lock.unlock()

		queue.async { [weak self] in
			guard let self else { return }
			self.lock.lock()
			guard self.generation == requestGeneration else {
				self.lock.unlock()
				return
			}
			self.lock.unlock()
			let fm = FileManager.default
			let exists = fm.fileExists(atPath: path)
			let mtime: TimeInterval
			var icon: NSImage?
			if exists {
				if let attrs = try? fm.attributesOfItem(atPath: path),
				   let date = attrs[.modificationDate] as? Date {
					mtime = date.timeIntervalSince1970
				} else {
					mtime = 0
				}
				self.lock.lock()
				guard self.generation == requestGeneration else {
					self.lock.unlock()
					return
				}
				let shouldResolveIcon = self.inFlightRequests[path]?.includeIcon ?? includeIcon
				self.lock.unlock()
				icon = shouldResolveIcon ? NSWorkspace.shared.icon(forFile: path) : nil
			} else {
				mtime = 0
				icon = nil
			}
			self.lock.lock()
			guard self.generation == requestGeneration else {
				self.lock.unlock()
				return
			}
			let needsLateIcon = exists && icon == nil && (self.inFlightRequests[path]?.includeIcon == true)
			self.lock.unlock()
			if needsLateIcon {
				icon = NSWorkspace.shared.icon(forFile: path)
			}
			let metadata = CachedLocalFileMetadata(
				exists: exists,
				modificationTimestamp: mtime,
				icon: icon,
				fetchedAt: Date()
			)
			self.lock.lock()
			guard self.generation == requestGeneration else {
				self.lock.unlock()
				return
			}
			self.storeLocked(metadata, forPath: path)
			let callbacks = self.inFlightRequests.removeValue(forKey: path)?.callbacks ?? []
			self.lock.unlock()
			DispatchQueue.main.async {
				for callback in callbacks {
					callback(metadata)
				}
			}
		}
	}
}

// MARK: - Native Overlay Scrollbars

final class ArcOverlayScrollerEnforcerView: NSView {
	private var styleObserver: NSObjectProtocol?
	var isDarkAppearance: Bool? {
		didSet {
			if oldValue != isDarkAppearance {
				applyIfPossible()
			}
		}
	}
	var subtleSidebarScroller: Bool = false {
		didSet {
			if oldValue != subtleSidebarScroller {
				applyIfPossible()
			}
		}
	}

	static func applyOverlayStyle(
		to scrollView: NSScrollView,
		isDark: Bool? = nil,
		subtleSidebarScroller: Bool = false
	) {
		if scrollView.scrollerStyle != .overlay {
			scrollView.scrollerStyle = .overlay
		}
		if !scrollView.autohidesScrollers {
			scrollView.autohidesScrollers = true
		}
		if scrollView.hasHorizontalScroller {
			scrollView.hasHorizontalScroller = false
		}
		if scrollView.drawsBackground {
			scrollView.drawsBackground = false
		}
		if scrollView.contentView.drawsBackground {
			scrollView.contentView.drawsBackground = false
		}
		if let isDark {
			let targetKnobStyle: NSScroller.KnobStyle = isDark ? .light : .dark
			if scrollView.scrollerKnobStyle != targetKnobStyle {
				scrollView.scrollerKnobStyle = targetKnobStyle
			}
			let targetAppearanceName: NSAppearance.Name = isDark ? .darkAqua : .aqua
			if scrollView.appearance?.name != targetAppearanceName {
				scrollView.appearance = NSAppearance(named: targetAppearanceName)
			}
			if let verticalScroller = scrollView.verticalScroller {
				if verticalScroller.scrollerStyle != .overlay {
					verticalScroller.scrollerStyle = .overlay
				}
				if verticalScroller.knobStyle != targetKnobStyle {
					verticalScroller.knobStyle = targetKnobStyle
				}
				if subtleSidebarScroller {
					if verticalScroller.controlSize != .small {
						verticalScroller.controlSize = .small
					}
					let targetAlpha: CGFloat = isDark ? 0.55 : 0.72
					if abs(verticalScroller.alphaValue - targetAlpha) > 0.01 {
						verticalScroller.alphaValue = targetAlpha
					}
				}
			}
		}
	}

	func applyIfPossible() {
		if let scrollView = enclosingScrollView {
			Self.applyOverlayStyle(
				to: scrollView,
				isDark: isDarkAppearance,
				subtleSidebarScroller: subtleSidebarScroller
			)
		}
	}

	override func layout() {
		super.layout()
		applyIfPossible()
	}

	override func viewDidMoveToSuperview() {
		super.viewDidMoveToSuperview()
		applyIfPossible()
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		applyIfPossible()
		if window != nil, styleObserver == nil {
			styleObserver = NotificationCenter.default.addObserver(
				forName: NSScroller.preferredScrollerStyleDidChangeNotification,
				object: nil,
				queue: .main
			) { [weak self] _ in
				self?.applyIfPossible()
			}
		} else if window == nil, let styleObserver {
			NotificationCenter.default.removeObserver(styleObserver)
			self.styleObserver = nil
		}
	}

	deinit {
		if let styleObserver {
			NotificationCenter.default.removeObserver(styleObserver)
		}
	}
}

struct ArcOverlayScrollerBridge: NSViewRepresentable {
	var isDark: Bool? = nil
	var subtleSidebarScroller: Bool = false

	func makeNSView(context: Context) -> ArcOverlayScrollerEnforcerView {
		let view = ArcOverlayScrollerEnforcerView(frame: .zero)
		view.isDarkAppearance = isDark
		view.subtleSidebarScroller = subtleSidebarScroller
		return view
	}

	func updateNSView(_ nsView: ArcOverlayScrollerEnforcerView, context: Context) {
		nsView.isDarkAppearance = isDark
		nsView.subtleSidebarScroller = subtleSidebarScroller
		nsView.applyIfPossible()
	}
}

extension View {
	/// Forces the enclosing AppKit NSScrollView to use translucent macOS overlay
	/// scrollbars instead of a legacy opaque scrollbar track.
	func arcOverlayScrollbars(
		isDark: Bool? = nil,
		subtleSidebarScroller: Bool = false
	) -> some View {
		background(
			ArcOverlayScrollerBridge(
				isDark: isDark,
				subtleSidebarScroller: subtleSidebarScroller
			)
			.frame(width: 0, height: 0)
			.allowsHitTesting(false)
		)
	}
}

// MARK: - QuickLook Thumbnail Cache & View

final class QuickLookThumbnailCache {
	static let shared = QuickLookThumbnailCache()

	private let cache: NSCache<NSString, NSImage> = {
		let cache = NSCache<NSString, NSImage>()
		cache.countLimit = 240
		return cache
	}()

	private var latestKeyByRequestDescriptor: [String: String] = [:]
	private var inFlightCallbacks: [String: [(NSImage?) -> Void]] = [:]

	static func requestDescriptor(path: String, size: CGSize, scale: CGFloat) -> String {
		let normalized = LocalFileMetadataCache.normalizedPath(path)
		return "\(normalized)|\(Int(size.width.rounded()))x\(Int(size.height.rounded()))@\(Int(max(1.0, scale).rounded()))"
	}

	static func cacheKey(path: String, modificationTimestamp mtime: TimeInterval, size: CGSize, scale: CGFloat) -> String {
		let normalized = LocalFileMetadataCache.normalizedPath(path)
		return "\(normalized)|\(Int(mtime))|\(Int(size.width.rounded()))x\(Int(size.height.rounded()))@\(Int(max(1.0, scale).rounded()))"
	}

	func cachedThumbnail(forKey key: String) -> NSImage? {
		cache.object(forKey: key as NSString)
	}

	func cachedThumbnail(forPath path: String, size: CGSize, scale: CGFloat) -> NSImage? {
		let descriptor = Self.requestDescriptor(path: path, size: size, scale: scale)
		guard let key = latestKeyByRequestDescriptor[descriptor] else {
			return nil
		}
		return cache.object(forKey: key as NSString)
	}

	func requestThumbnail(
		forPath path: String,
		size: CGSize,
		scale: CGFloat,
		completion: @escaping (NSImage?) -> Void
	) {
		let trimmed = LocalFileMetadataCache.normalizedPath(path)
		guard !trimmed.isEmpty else {
			completion(nil)
			return
		}
		let normalizedScale = max(1.0, scale)
		let descriptor = Self.requestDescriptor(path: trimmed, size: size, scale: normalizedScale)

		LocalFileMetadataCache.shared.resolve(path: trimmed, includeIcon: false) { [weak self] metadata in
			guard let self else {
				completion(nil)
				return
			}
			guard metadata.exists else {
				self.latestKeyByRequestDescriptor.removeValue(forKey: descriptor)
				completion(nil)
				return
			}
			let key = Self.cacheKey(
				path: trimmed,
				modificationTimestamp: metadata.modificationTimestamp,
				size: size,
				scale: normalizedScale
			)
			if let cached = self.cache.object(forKey: key as NSString) {
				self.latestKeyByRequestDescriptor[descriptor] = key
				completion(cached)
				return
			}
			if self.inFlightCallbacks[key] != nil {
				self.inFlightCallbacks[key]?.append(completion)
				return
			}
			self.inFlightCallbacks[key] = [completion]

			let url = URL(fileURLWithPath: trimmed)
			let request = QLThumbnailGenerator.Request(
				fileAt: url,
				size: size,
				scale: normalizedScale,
				representationTypes: .thumbnail
			)
			QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
				let image = representation?.nsImage
				DispatchQueue.main.async {
					guard let self else { return }
					if let image {
						self.cache.setObject(image, forKey: key as NSString)
						self.latestKeyByRequestDescriptor[descriptor] = key
					}
					let callbacks = self.inFlightCallbacks.removeValue(forKey: key) ?? []
					for callback in callbacks {
						callback(image)
					}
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
	var fillContainer: Bool = false

	@Environment(\.displayScale) private var displayScale
	@State private var thumbnail: NSImage?
	@State private var loadedKey: String = ""

	var body: some View {
		Group {
			if let thumbnail {
				if fillContainer {
					Color.clear
						.frame(maxWidth: .infinity)
						.frame(height: size.height)
						.overlay(
							Image(nsImage: thumbnail)
								.renderingMode(.original)
								.resizable()
								.interpolation(.high)
								.scaledToFill()
						)
						.clipped()
						.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
				} else if fillAspect {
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
			} else if fillContainer {
				Color.clear
					.frame(maxWidth: .infinity)
					.frame(height: size.height)
					.overlay(
						Image(nsImage: fallbackIcon)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: 32, height: 32)
					)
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
		.onValueChange(of: displayScale) { _ in
			loadIfNeeded()
		}
	}

	private func loadIfNeeded() {
		let trimmed = LocalFileMetadataCache.normalizedPath(filePath)
		let effectiveScale = max(1.0, displayScale)
		let requestSize = CGSize(width: max(32, size.width), height: max(32, size.height))
		let descriptor = QuickLookThumbnailCache.requestDescriptor(
			path: trimmed,
			size: requestSize,
			scale: effectiveScale
		)
		guard loadedKey != descriptor else { return }
		loadedKey = descriptor
		guard !trimmed.isEmpty else {
			thumbnail = nil
			return
		}
		if let cached = QuickLookThumbnailCache.shared.cachedThumbnail(
			forPath: trimmed,
			size: requestSize,
			scale: effectiveScale
		) {
			thumbnail = cached
		} else {
			thumbnail = nil
		}
		QuickLookThumbnailCache.shared.requestThumbnail(
			forPath: trimmed,
			size: requestSize,
			scale: effectiveScale
		) { image in
			if loadedKey == descriptor {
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

	var candidateFileURL: URL? {
		switch source {
		case .download(let record):
			return record.completedFileURL
		case .localMedia(let media):
			return media.filePath.isEmpty ? nil : media.fileURL
		}
	}

	var finderDragURL: URL? {
		switch source {
		case .download(let record):
			return record.finderDragURL
		case .localMedia(let media):
			guard !media.filePath.isEmpty,
			      FileManager.default.fileExists(atPath: media.filePath) else {
				return nil
			}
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

	private static let localizedScreenshotPrefixes: [String] = [
		"screenshot ",
		"screen shot ",
		"cleanshot",
		// Simplified & Traditional Chinese
		"\u{622A}\u{5C4F}",
		"\u{5C4F}\u{5E55}\u{5FEB}\u{7167}",
		"\u{622A}\u{5716}",
		"\u{87A2}\u{5E55}\u{622A}\u{5716}",
		"\u{87A2}\u{5E55}\u{5FEB}\u{7167}",
		// Japanese & Korean
		"\u{30B9}\u{30AF}\u{30EA}\u{30FC}\u{30F3}\u{30B7}\u{30E7}\u{30C3}\u{30C8}",
		"\u{C2A4}\u{D06C}\u{B9B0}\u{C0F7}",
		// European macOS localized defaults
		"bildschirmfoto ",
		"capture d\u{2019}\u{00E9}cran ",
		"capture d'\u{00E9}cran ",
		"captura de pantalla ",
		"captura de tela ",
		"captura de ecr\u{00E3} ",
		"istantanea schermo ",
		"schermafbeelding ",
		"sk\u{00E4}rmavbild ",
		"skjermbilde ",
		"sk\u{00E6}rmbillede ",
		// Russian
		"\u{0441}\u{043D}\u{0438}\u{043C}\u{043E}\u{043A} \u{044D}\u{043A}\u{0440}\u{0430}\u{043D}\u{0430} "
	]

	static func classifyMediaKind(
		fileName: String,
		pathExtension ext: String,
		customScreenshotPrefix: String? = nil
	) -> LocalMediaKind? {
		let loweredExt = ext.lowercased()
		if videoExtensions.contains(loweredExt) {
			return .video
		}
		guard imageExtensions.contains(loweredExt) else { return nil }
		let loweredName = fileName.lowercased()
		if loweredName.contains("screenshot")
			|| localizedScreenshotPrefixes.contains(where: { loweredName.hasPrefix($0) }) {
			return .screenshot
		}
		let configuredPrefix = customScreenshotPrefix
			?? UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "name")
		if let configuredPrefix {
			let trimmedPrefix = configuredPrefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			if !trimmedPrefix.isEmpty && loweredName.hasPrefix(trimmedPrefix) {
				return .screenshot
			}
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

	static func defaultDocumentsDirectory(fileManager: FileManager = .default) -> URL? {
		fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
	}

	static func defaultDownloadsDirectory(fileManager: FileManager = .default) -> URL? {
		fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first
	}

	static func scanAsync(
		includeDownloadsDirectory: Bool,
		includeDocumentsDirectory: Bool = true,
		limit: Int = 60,
		hideStore: LibraryMediaHideStore = .shared,
		completion: @escaping ([LocalMediaItem]) -> Void
	) {
		var directories: [URL] = []
		if let desktop = defaultDesktopDirectory() {
			directories.append(desktop)
		}
		if includeDocumentsDirectory, let documents = defaultDocumentsDirectory() {
			directories.append(documents)
		}
		if includeDownloadsDirectory, let downloads = defaultDownloadsDirectory() {
			directories.append(downloads)
		}
		DispatchQueue.global(qos: .userInitiated).async {
			let items = scanDirectories(directories, limit: limit)
			DispatchQueue.main.async {
				let filtered = hideStore.filterVisible(items)
				completion(filtered)
			}
		}
	}
}

final class LibraryMediaHideStore: ObservableObject {
	static let shared = LibraryMediaHideStore()
	static let storageKey = "riarc.library.hiddenLocalMediaPaths"

	private let defaults: UserDefaults
	@Published private(set) var hiddenPaths: Set<String>

	private var shouldSkipHeadlessStandardPersistence: Bool {
		defaults === UserDefaults.standard && NSApp?.activationPolicy() == .prohibited
	}

	init(userDefaults: UserDefaults = .standard) {
		self.defaults = userDefaults
		if userDefaults === UserDefaults.standard && NSApp?.activationPolicy() == .prohibited {
			self.hiddenPaths = []
		} else {
			let stored = userDefaults.stringArray(forKey: Self.storageKey) ?? []
			self.hiddenPaths = Set(stored.map(Self.normalizePath).filter { !$0.isEmpty })
		}
	}

	static func normalizePath(_ filePath: String) -> String {
		let trimmed = filePath.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }
		return (trimmed as NSString).standardizingPath
	}

	func hide(filePath: String) {
		let normalized = Self.normalizePath(filePath)
		guard !normalized.isEmpty else { return }
		guard hiddenPaths.insert(normalized).inserted else { return }
		persist()
	}

	func unhide(filePath: String) {
		let normalized = Self.normalizePath(filePath)
		guard hiddenPaths.remove(normalized) != nil else { return }
		persist()
	}

	func unhideAll() {
		guard !hiddenPaths.isEmpty else { return }
		hiddenPaths.removeAll()
		persist()
	}

	func isHidden(filePath: String) -> Bool {
		let normalized = Self.normalizePath(filePath)
		return !normalized.isEmpty && hiddenPaths.contains(normalized)
	}

	func filterVisible(_ items: [LocalMediaItem]) -> [LocalMediaItem] {
		guard !hiddenPaths.isEmpty else { return items }
		return items.filter { !isHidden(filePath: $0.filePath) }
	}

	private func persist() {
		guard !shouldSkipHeadlessStandardPersistence else { return }
		if hiddenPaths.isEmpty {
			defaults.removeObject(forKey: Self.storageKey)
		} else {
			defaults.set(Array(hiddenPaths).sorted(), forKey: Self.storageKey)
		}
	}
}

// MARK: - Shared Library Header (Popover Filter), Scroll Fade & Empty State

struct LibraryPopoverFilterHeader<FilterContent: View>: View {
	let searchPlaceholder: String
	let filterTitle: String
	let filterHelp: String
	@Binding var searchQuery: String
	@Binding var isFilterPresented: Bool
	let hasActiveFilters: Bool
	let embedded: Bool
	let colors: BrowserColors
	var onClearSearch: (() -> Void)? = nil
	@ViewBuilder let filterContent: () -> FilterContent

	@State private var filterHovered = false

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var filterFill: Color {
		if hasActiveFilters {
			return embedded ? Color(nsColor: colors.selected) : Color.primary.opacity(0.12)
		}
		if filterHovered || isFilterPresented {
			return embedded ? Color(nsColor: colors.selected).opacity(0.8) : Color.primary.opacity(0.10)
		}
		return embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)
	}

	var body: some View {
		HStack(spacing: LibrarySearchFilterBarMetrics.headerControlSpacing) {
			HStack(spacing: LibrarySearchFilterBarMetrics.searchContentSpacing) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: LibrarySearchFilterBarMetrics.searchIconSize, weight: .semibold))
					.foregroundColor(secondaryInk)

				TextField(searchPlaceholder, text: $searchQuery)
					.textFieldStyle(.plain)
					.font(.system(size: LibrarySearchFilterBarMetrics.searchFontSize))
					.foregroundColor(primaryInk)

				if !searchQuery.isEmpty {
					Button {
						if let onClearSearch {
							onClearSearch()
						} else {
							searchQuery = ""
						}
					} label: {
						Image(systemName: "xmark.circle.fill")
							.font(.system(size: LibrarySearchFilterBarMetrics.clearIconSize))
							.foregroundColor(secondaryInk)
					}
					.buttonStyle(.plain)
					.focusable(false)
					.accessibilityLabel(Text("Clear Search"))
				}
			}
			.padding(.horizontal, LibrarySearchFilterBarMetrics.searchHorizontalPadding)
			.frame(height: HistoryLayoutMetrics.headerControlHeight)
			.background(
				RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
					.fill(embedded ? Color(nsColor: colors.location) : Color(nsColor: .controlBackgroundColor))
			)
			.sidebarSurfaceColorScheme(isDark: colors.isDark, when: embedded)

			Button {
				isFilterPresented.toggle()
			} label: {
				ZStack(alignment: .topTrailing) {
					Image(systemName: "slider.horizontal.3")
						.font(.system(size: LibrarySearchFilterBarMetrics.filterIconSize, weight: .medium))
						.foregroundColor(
							(filterHovered || isFilterPresented || hasActiveFilters)
								? primaryInk
								: secondaryInk
						)
						.frame(width: HistoryLayoutMetrics.headerControlHeight, height: HistoryLayoutMetrics.headerControlHeight)

					if hasActiveFilters {
						Circle()
							.fill(primaryInk.opacity(0.75))
							.frame(width: 5, height: 5)
							.offset(x: -7, y: 7)
					}
				}
				.background(
					RoundedRectangle(cornerRadius: HistoryLayoutMetrics.headerCornerRadius, style: .continuous)
						.fill(filterFill)
				)
			}
			.buttonStyle(.plain)
			.focusable(false)
			.onHover { filterHovered = $0 }
			.arcHoverTransition(value: filterHovered)
			.help(filterHelp)
			.accessibilityLabel(Text(filterHelp))
			.popover(isPresented: $isFilterPresented, arrowEdge: .bottom) {
				VStack(alignment: .leading, spacing: 12) {
					Text(filterTitle)
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundColor(primaryInk)

					filterContent()
				}
				.padding(14)
				.frame(width: 248, alignment: .leading)
				.sidebarSurfaceColorScheme(isDark: colors.isDark, when: embedded)
			}
		}
	}
}

struct LibraryScrollEdgeFadeMask: View {
	var topHeight: CGFloat = HistoryLayoutMetrics.scrollFadeHeight
	var bottomHeight: CGFloat = 16

	var body: some View {
		VStack(spacing: 0) {
			LinearGradient(
				colors: [.clear, .black],
				startPoint: .top,
				endPoint: .bottom
			)
			.frame(height: topHeight)

			Color.black

			LinearGradient(
				colors: [.black, .clear],
				startPoint: .top,
				endPoint: .bottom
			)
			.frame(height: bottomHeight)
		}
	}
}

struct LibraryEmptyStateView: View {
	let systemImage: String
	let title: String
	let subtitle: String?
	let secondaryInk: Color

	var body: some View {
		VStack(spacing: 6) {
			Image(systemName: systemImage)
				.font(.system(size: 24, weight: .regular))
				.foregroundColor(secondaryInk.opacity(0.72))
				.padding(.bottom, 2)

			Text(title)
				.font(.system(size: 13, weight: .semibold))
				.foregroundColor(secondaryInk)

			if let subtitle, !subtitle.isEmpty {
				Text(subtitle)
					.font(.system(size: 11.5))
					.foregroundColor(secondaryInk.opacity(0.82))
					.multilineTextAlignment(.center)
					.lineSpacing(2)
					.padding(.horizontal, 18)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

enum LibraryMediaClipboard {
	static func copyFile(at url: URL) {
		if url.pathExtension.lowercased() == "png",
		   let data = try? Data(contentsOf: url),
		   !data.isEmpty {
			DefaultClipboard.make().writePNG(data)
			return
		}
		if SystemClipboardClient.isDirectSystemPasteboardForbidden {
			DefaultClipboard.make().writeString(url.path)
			return
		}
		let pasteboard = NSPasteboard.general
		pasteboard.clearContents()
		pasteboard.writeObjects([url as NSURL])
	}
}

final class LibraryQuickLookPresenter: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
	static let shared = LibraryQuickLookPresenter()

	private var previewURLs: [URL] = []

	func preview(url: URL) {
		preview(urls: [url], initialIndex: 0)
	}

	func preview(urls: [URL], initialIndex: Int = 0) {
		guard !urls.isEmpty else { return }
		previewURLs = urls
		guard let panel = QLPreviewPanel.shared() else { return }
		panel.dataSource = self
		panel.delegate = self
		panel.currentPreviewItemIndex = min(max(0, initialIndex), urls.count - 1)
		panel.reloadData()
		panel.makeKeyAndOrderFront(nil)
	}

	func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
		previewURLs.count
	}

	func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
		guard previewURLs.indices.contains(index) else { return nil }
		return previewURLs[index] as NSURL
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
	@ObservedObject var hideStore: LibraryMediaHideStore = .shared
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

	private var visibleLibraryMediaItems: [LocalMediaItem] {
		let dismissed = model.dismissedLocalMediaPaths
		let persisted = hideStore.hiddenPaths
		guard !dismissed.isEmpty || !persisted.isEmpty else { return model.libraryMediaItems }
		return model.libraryMediaItems.filter { item in
			let normalized = LibraryMediaHideStore.normalizePath(item.filePath)
			return !dismissed.contains(normalized)
				&& !dismissed.contains(item.filePath)
				&& !persisted.contains(normalized)
		}
	}

	private var filteredItems: [LocalMediaItem] {
		let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
		return visibleLibraryMediaItems.filter { item in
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
		VStack(alignment: .leading, spacing: 0) {
			LibraryPopoverFilterHeader(
				searchPlaceholder: "Search Media…",
				filterTitle: "Filter Media",
				filterHelp: "Filter Media",
				searchQuery: $searchQuery,
				isFilterPresented: $isFiltering,
				hasActiveFilters: !selectedKinds.isEmpty,
				embedded: true,
				colors: colors
			) {
				VStack(alignment: .leading, spacing: 6) {
					Text("Media Type")
						.font(.system(size: LibrarySearchFilterBarMetrics.filterSectionLabelFontSize, weight: .semibold))
						.foregroundColor(secondaryInk)

					ArcWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
						ForEach(LocalMediaKind.allCases) { kind in
							let isSelected = selectedKinds.contains(kind)
							LibraryFilterChipButton(
								isSelected: isSelected,
								embedded: true,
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

				if !selectedKinds.isEmpty {
					HStack(spacing: 8) {
						Button("Reset Filters") {
							selectedKinds.removeAll()
						}
						.buttonStyle(.plain)
						.font(.system(size: 11.5, weight: .medium))
						.foregroundColor(secondaryInk)
						Spacer()
					}
				}
			}
			.padding(.horizontal, HistoryLayoutMetrics.horizontalInset)
			.padding(.top, HistoryLayoutMetrics.embeddedHeaderTopInset)
			.padding(.bottom, HistoryLayoutMetrics.headerBottomInset)

			if dateSections.isEmpty {
				LibraryEmptyStateView(
					systemImage: "photo.on.rectangle.angled",
					title: visibleLibraryMediaItems.isEmpty ? "Nothing here yet!" : "No matching media",
					subtitle: visibleLibraryMediaItems.isEmpty
						? "Screenshots and media from Desktop, Documents, and Downloads appear here."
						: "Try a different search or filter.",
					secondaryInk: secondaryInk
				)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 8) {
						ForEach(Array(dateSections.enumerated()), id: \.element.id) { index, section in
							Text(section.title)
								.font(.system(size: HistoryLayoutMetrics.sectionHeaderFontSize, weight: .semibold))
								.foregroundColor(secondaryInk.opacity(0.9))
								.padding(.horizontal, 4)
								.padding(
									.top,
									index == 0
										? HistoryLayoutMetrics.sectionFirstTopSpacing
										: HistoryLayoutMetrics.sectionTopSpacing
								)
								.padding(.bottom, HistoryLayoutMetrics.sectionBottomSpacing)

							let columns = [
								GridItem(.flexible(minimum: 80), spacing: 14),
								GridItem(.flexible(minimum: 80), spacing: 14)
							]
							LazyVGrid(columns: columns, spacing: 16) {
								ForEach(section.items) { item in
									MediaGridTileView(
										item: item,
										colors: colors,
										onPreview: {
											let allURLs = filteredItems.map(\.fileURL)
											let startIndex = filteredItems.firstIndex(where: { $0.id == item.id }) ?? 0
											LibraryQuickLookPresenter.shared.preview(urls: allURLs, initialIndex: startIndex)
										},
										onOpen: {
											NSWorkspace.shared.open(item.fileURL)
											isPresented = false
										},
										onCopy: {
											LibraryMediaClipboard.copyFile(at: item.fileURL)
										},
										onReveal: {
											NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
										},
										onHide: {
											hideStore.hide(filePath: item.filePath)
											model.dismissLocalMediaFromStack(filePath: item.filePath)
										}
									)
								}
							}
						}
					}
					.padding(.leading, HistoryLayoutMetrics.horizontalInset)
					.padding(.trailing, HistoryLayoutMetrics.scrollTrailingInset)
					.padding(.top, 2)
					.padding(.bottom, 16)
					.arcOverlayScrollbars(isDark: colors.isDark, subtleSidebarScroller: true)
				}
				.mask(LibraryScrollEdgeFadeMask())
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.onAppear {
			model.refreshLocalMedia(includeDownloadsDirectory: true)
		}
	}
}

enum LibraryMediaTileMetrics {
	static let thumbnailHeight: CGFloat = 86
	static let thumbnailCornerRadius: CGFloat = 8
	static let thumbnailRequestWidth: CGFloat = 180
	static let usesLetterboxBackdrop = false
	static let wrapsTitleInHoverBox = false
}

struct MediaGridTileView: View {
	let item: LocalMediaItem
	let colors: BrowserColors
	var onPreview: (() -> Void)? = nil
	let onOpen: () -> Void
	var onCopy: (() -> Void)? = nil
	let onReveal: () -> Void
	var onHide: (() -> Void)? = nil

	@State private var hovered = false
	@State private var resolvedIcon: NSImage?

	private var fallbackIcon: NSImage {
		resolvedIcon ?? DownloadFileIcon.typeIcon(forFileName: item.fileName)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			ZStack(alignment: .topTrailing) {
				QuickLookThumbnailView(
					filePath: item.filePath,
					fallbackIcon: fallbackIcon,
					size: CGSize(
						width: LibraryMediaTileMetrics.thumbnailRequestWidth,
						height: LibraryMediaTileMetrics.thumbnailHeight
					),
					cornerRadius: LibraryMediaTileMetrics.thumbnailCornerRadius,
					fillAspect: true,
					fillContainer: true
				)
				.overlay(
					RoundedRectangle(cornerRadius: LibraryMediaTileMetrics.thumbnailCornerRadius, style: .continuous)
						.fill(hovered ? Color.white.opacity(colors.isDark ? 0.06 : 0.10) : Color.clear)
				)
				.overlay(
					RoundedRectangle(cornerRadius: LibraryMediaTileMetrics.thumbnailCornerRadius, style: .continuous)
						.strokeBorder(
							colors.isDark
								? Color.white.opacity(hovered ? 0.24 : 0.11)
								: Color.black.opacity(hovered ? 0.18 : 0.08),
							lineWidth: hovered ? 1.0 : 0.5
						)
				)
				.clipShape(RoundedRectangle(cornerRadius: LibraryMediaTileMetrics.thumbnailCornerRadius, style: .continuous))

				if hovered {
					HStack(spacing: 4) {
						if let onCopy {
							MediaTileHoverCircleButton(
								symbol: "doc.on.doc",
								help: "Copy",
								action: onCopy
							)
						}

						MediaTileHoverCircleButton(
							symbol: "folder",
							help: "Reveal in Finder",
							action: onReveal
						)
					}
					.padding(6)
				}
			}

			Text(item.fileName)
				.font(.system(size: 12, weight: .semibold))
				.foregroundColor(Color(nsColor: colors.text))
				.lineLimit(1)
				.truncationMode(.tail)
		}
		.contentShape(Rectangle())
		.onTapGesture(count: 2) {
			onOpen()
		}
		.onTapGesture(count: 1) {
			if let onPreview {
				onPreview()
			} else {
				onOpen()
			}
		}
		.contextMenu {
			Button("Open") { onOpen() }
			if let onPreview {
				Button("Quick Look") { onPreview() }
			}
			if let onCopy {
				Button("Copy") { onCopy() }
			}
			Button("Reveal in Finder") { onReveal() }
			if let onHide {
				Divider()
				Button("Hide") { onHide() }
			}
		}
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.onDrag {
			NSItemProvider(contentsOf: item.fileURL) ?? NSItemProvider()
		}
		.onAppear {
			refreshFileIcon()
		}
		.onValueChange(of: item.filePath) { _ in
			refreshFileIcon()
		}
	}

	private func refreshFileIcon() {
		let path = item.filePath
		if let cached = LocalFileMetadataCache.shared.cachedIcon(forPath: path) {
			resolvedIcon = cached
			return
		}
		LocalFileMetadataCache.shared.resolve(path: path, includeIcon: true) { metadata in
			if item.filePath == path {
				resolvedIcon = metadata.icon
			}
		}
	}
}

private struct MediaTileHoverCircleButton: View {
	let symbol: String
	let help: String
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: 10.5, weight: .medium))
				.foregroundColor(.white)
				.frame(width: 22, height: 22)
				.background(
					Circle()
						.fill(Color.black.opacity(hovered ? 0.82 : 0.66))
				)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.help(help)
		.accessibilityLabel(Text(help))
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
