import AppKit
import SwiftUI

enum SidebarSplitShareHelper {
	static func shareableURL(for urlString: String?) -> URL? {
		guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
		      !raw.isEmpty,
		      raw.lowercased() != "about:blank",
		      let url = URL(string: raw),
		      let scheme = url.scheme?.lowercased(),
		      scheme == "http" || scheme == "https" else {
			return nil
		}
		return url
	}

	static func shareableURLs(for nodes: [SidebarTreeNode]) -> [URL] {
		nodes.compactMap { node in
			shareableURL(for: node.urlString ?? node.anchorURL)
		}
	}

	static func presentSharePicker(for urls: [URL]) {
		guard !urls.isEmpty else { return }
		DispatchQueue.main.async {
			guard let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible),
			      let anchorView = window.contentView else {
				return
			}
			let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
			let localPoint = anchorView.convert(windowPoint, from: nil)
			let clampedX = min(max(anchorView.bounds.minX + 8, localPoint.x), max(anchorView.bounds.minX + 8, anchorView.bounds.maxX - 8))
			let clampedY = min(max(anchorView.bounds.minY + 8, localPoint.y), max(anchorView.bounds.minY + 8, anchorView.bounds.maxY - 8))
			let anchorRect = NSRect(x: clampedX, y: clampedY, width: 1, height: 1)
			let picker = NSSharingServicePicker(items: urls)
			picker.show(relativeTo: anchorRect, of: anchorView, preferredEdge: .minY)
		}
	}
}

private protocol NativeSharingServiceLookup {
	static func availableServices(forItems items: [Any]) -> [NSSharingService]
}

extension NSSharingService: NativeSharingServiceLookup {
	@available(macOS, deprecated: 13.0)
	static func availableServices(forItems items: [Any]) -> [NSSharingService] {
		sharingServices(forItems: items)
	}
}

struct SidebarShareServiceEntry: Identifiable {
	let id: String
	let title: String
	let icon: NSImage
	let service: NSSharingService
}

enum SidebarShareServiceProvider {
	private static let cacheTTL: TimeInterval = 60
	private static var cachedEntries: [SidebarShareServiceEntry] = []
	private static var cachedAt: Date?

	static func servicesForWebURL(now: Date = Date()) -> [SidebarShareServiceEntry] {
		if let cachedAt, now.timeIntervalSince(cachedAt) < cacheTTL, !cachedEntries.isEmpty {
			return cachedEntries
		}
		let probeURL = URL(string: "https://example.com")!
		let excludedReadingListTitle = NSSharingService(named: .addToSafariReadingList)?.title
		let rawServices = (NSSharingService.self as NativeSharingServiceLookup.Type)
			.availableServices(forItems: [probeURL])

		var seenTitles: Set<String> = []
		var entries: [SidebarShareServiceEntry] = []
		for (index, service) in rawServices.enumerated() {
			let title = service.menuItemTitle.isEmpty ? service.title : service.menuItemTitle
			guard !title.isEmpty else { continue }
			if let excludedReadingListTitle,
			   (service.title == excludedReadingListTitle || title == excludedReadingListTitle) {
				continue
			}
			guard seenTitles.insert(title).inserted else { continue }
			let icon = normalizedMenuIcon(from: service.image)
			entries.append(
				SidebarShareServiceEntry(
					id: "\(index)-\(title)",
					title: title,
					icon: icon,
					service: service
				)
			)
		}
		cachedEntries = entries
		cachedAt = now
		return entries
	}

	private static func normalizedMenuIcon(from source: NSImage) -> NSImage {
		let size = NSSize(width: 16, height: 16)
		let image = NSImage(size: size, flipped: false) { rect in
			NSGraphicsContext.current?.imageInterpolation = .high
			source.draw(in: rect)
			return true
		}
		image.isTemplate = false
		return image
	}
}

struct SidebarShareMenu: View {
	let urlString: String?

	private var shareURL: URL? {
		SidebarSplitShareHelper.shareableURL(for: urlString)
	}

	var body: some View {
		if let url = shareURL {
			let services = SidebarShareServiceProvider.servicesForWebURL()
			if !services.isEmpty {
				Menu("Share") {
					ForEach(services) { entry in
						Button {
							entry.service.perform(withItems: [url])
						} label: {
							Label {
								Text(entry.title)
							} icon: {
								Image(nsImage: entry.icon)
							}
						}
					}
				}
			} else {
				ShareLink("Share", item: url)
			}
		} else {
			Menu("Share") {
				Text("No Shareable Link")
			}
			.disabled(true)
		}
	}
}

struct SidebarEditPinnedPageMenu: View {
	let isAwayFromAnchor: Bool
	let onReplaceWithCurrent: () -> Void
	let onEdit: () -> Void

	var body: some View {
		Menu("Edit Pinned Page") {
			Button("Replace Pinned URL with Current") {
				onReplaceWithCurrent()
			}
			.disabled(!isAwayFromAnchor)

			Button("Edit\u{2026}") {
				onEdit()
			}
		}
	}
}

struct SidebarFavoriteContextMenuContent: View {
	let item: SidebarFavoriteItem
	let model: SidebarViewModel
	let onChangeIcon: () -> Void
	let onRename: () -> Void
	let onEditPinnedURL: () -> Void

	private var canMute: Bool {
		item.isLive && (item.isAudible || item.isMuted)
	}

	private var currentProfileID: UUID? {
		model.snapshot.activeProfile?.id ?? model.snapshot.activeSpace?.profileID
	}

	var body: some View {
		if item.isAwayFromAnchor {
			Button("Back to Pinned URL") { model.resetToAnchor(item.id) }
			Divider()
		}
		Button("Copy Link") { model.copyItemLink(item.id) }
			.disabled(SidebarHeaderView.isBlankOrEmptyURL(item.urlString))
		Button("Copy URL as Markdown") { model.copyItemLinkAsMarkdown(item.id) }
			.disabled(SidebarHeaderView.isBlankOrEmptyURL(item.urlString))
		SidebarShareMenu(urlString: item.urlString)
		Divider()

		Button("Change Icon\u{2026}") { onChangeIcon() }
		Button("Rename\u{2026}") { onRename() }
		Button(item.isMuted ? "Unmute" : "Mute") {
			model.toggleMute(item.id)
		}
		.disabled(!canMute)

		SidebarEditPinnedPageMenu(
			isAwayFromAnchor: item.isAwayFromAnchor,
			onReplaceWithCurrent: { model.replaceAnchorURL(item.id) },
			onEdit: onEditPinnedURL
		)

		Divider()
		Button("Duplicate") { model.duplicateItem(item.id) }
		Menu("Move to") {
			Menu("Profile") {
				ForEach(model.snapshot.profiles) { profile in
					Toggle(
						isOn: Binding(
							get: { profile.id == currentProfileID },
							set: { _ in
								if profile.id != currentProfileID {
									model.moveFavorite(item.id, toProfile: profile.id)
								}
							}
						)
					) {
						Text(profile.name)
					}
				}
			}
		}

		Divider()
		if item.isLive && !item.isSleeping {
			Button("Sleep Tab") { model.sleepItem(item.id) }
		}
		if item.isLive {
			Button("Close Tab") { model.closeItem(id: item.id) }
		}
		Button("Remove Favorite") { model.removeFavoriteItem(item.id) }
	}
}

struct ArcFolderIconView: View, Animatable {
	var openProgress: CGFloat
	let colors: BrowserColors
	let tintColor: NSColor?

	init(isOpen: Bool, colors: BrowserColors, tintColor: NSColor?) {
		self.openProgress = isOpen ? 1.0 : 0.0
		self.colors = colors
		self.tintColor = tintColor
	}

	init(openProgress: CGFloat, colors: BrowserColors, tintColor: NSColor?) {
		self.openProgress = min(1.0, max(0.0, openProgress))
		self.colors = colors
		self.tintColor = tintColor
	}

	var animatableData: CGFloat {
		get { openProgress }
		set { openProgress = newValue }
	}

	struct GeometryMetrics: Equatable {
		let flapTopYFraction: CGFloat
		let flapTopLeftXFraction: CGFloat
		let flapTopRightXFraction: CGFloat
		let backRightXFraction: CGFloat
	}

	static func geometryMetrics(for progress: CGFloat) -> GeometryMetrics {
		let t = min(1.0, max(0.0, progress))
		func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
		return GeometryMetrics(
			flapTopYFraction: lerp(0.29, 0.40),
			flapTopLeftXFraction: lerp(0.08, 0.19),
			flapTopRightXFraction: lerp(0.92, 0.95),
			backRightXFraction: lerp(0.92, 0.86)
		)
	}

	private var strokeColor: Color {
		if let tintColor {
			return Color(nsColor: tintColor)
		}
		return colors.isDark
			? Color.white.opacity(0.94)
			: Color.black.opacity(0.72)
	}

	private var openFrontFillColor: Color {
		if let tintColor {
			return Color(nsColor: tintColor).opacity(colors.isDark ? 0.16 : 0.12)
		}
		return colors.isDark
			? Color.white.opacity(0.10)
			: Color.black.opacity(0.06)
	}

	var body: some View {
		let t = min(1.0, max(0.0, openProgress))
		Canvas { context, size in
			let w = size.width
			let h = size.height
			func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }

			let topY = h * 0.14
			let shoulderY = h * 0.30
			let bottomY = h * 0.87
			let leftX = w * 0.07
			let rightX = w * 0.93
			let tabRightX = w * 0.42
			let tabShoulderX = w * 0.54
			let r: CGFloat = 2.2

			var backPath = Path()
			backPath.move(to: CGPoint(x: leftX, y: bottomY - r))
			backPath.addLine(to: CGPoint(x: leftX, y: topY + r))
			backPath.addQuadCurve(to: CGPoint(x: leftX + r, y: topY), control: CGPoint(x: leftX, y: topY))
			backPath.addLine(to: CGPoint(x: tabRightX, y: topY))
			backPath.addQuadCurve(to: CGPoint(x: tabRightX + 1.4, y: topY + 1.1), control: CGPoint(x: tabRightX + 0.9, y: topY))
			backPath.addLine(to: CGPoint(x: tabShoulderX, y: shoulderY))
			backPath.addLine(to: CGPoint(x: rightX - r, y: shoulderY))
			backPath.addQuadCurve(to: CGPoint(x: rightX, y: shoulderY + r), control: CGPoint(x: rightX, y: shoulderY))
			backPath.addLine(to: CGPoint(x: rightX, y: bottomY - r))
			backPath.addQuadCurve(to: CGPoint(x: rightX - r, y: bottomY), control: CGPoint(x: rightX, y: bottomY))
			backPath.addLine(to: CGPoint(x: leftX + r, y: bottomY))
			backPath.addQuadCurve(to: CGPoint(x: leftX, y: bottomY - r), control: CGPoint(x: leftX, y: bottomY))
			backPath.closeSubpath()

			let strokeStyle = StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)

			if t < 0.01 {
				let headerBottomY = shoulderY + 0.8
				var headerPath = Path()
				headerPath.move(to: CGPoint(x: leftX, y: headerBottomY))
				headerPath.addLine(to: CGPoint(x: leftX, y: topY + r))
				headerPath.addQuadCurve(to: CGPoint(x: leftX + r, y: topY), control: CGPoint(x: leftX, y: topY))
				headerPath.addLine(to: CGPoint(x: tabRightX, y: topY))
				headerPath.addQuadCurve(to: CGPoint(x: tabRightX + 1.4, y: topY + 1.1), control: CGPoint(x: tabRightX + 0.9, y: topY))
				headerPath.addLine(to: CGPoint(x: tabShoulderX, y: shoulderY))
				headerPath.addLine(to: CGPoint(x: rightX - r, y: shoulderY))
				headerPath.addQuadCurve(to: CGPoint(x: rightX, y: shoulderY + r), control: CGPoint(x: rightX, y: shoulderY))
				headerPath.addLine(to: CGPoint(x: rightX, y: headerBottomY))
				headerPath.closeSubpath()

				context.fill(headerPath, with: .color(strokeColor))
				context.stroke(backPath, with: .color(strokeColor), style: strokeStyle)
			} else {
				context.stroke(backPath, with: .color(strokeColor), style: strokeStyle)

				let flapTopY = h * lerp(0.28, 0.44)
				let flapTopLeftX = w * lerp(0.09, 0.16)
				let flapTopRightX = w * lerp(0.91, 0.95)
				let flapBottomLeftX = w * lerp(0.09, 0.10)
				let flapBottomRightX = w * lerp(0.91, 0.86)

				var flapPath = Path()
				flapPath.move(to: CGPoint(x: flapTopLeftX + r, y: flapTopY))
				flapPath.addLine(to: CGPoint(x: flapTopRightX - r, y: flapTopY))
				flapPath.addQuadCurve(to: CGPoint(x: flapTopRightX, y: flapTopY + r), control: CGPoint(x: flapTopRightX, y: flapTopY))
				flapPath.addLine(to: CGPoint(x: flapBottomRightX, y: bottomY - r))
				flapPath.addQuadCurve(to: CGPoint(x: flapBottomRightX - r, y: bottomY), control: CGPoint(x: flapBottomRightX, y: bottomY))
				flapPath.addLine(to: CGPoint(x: flapBottomLeftX + r, y: bottomY))
				flapPath.addQuadCurve(to: CGPoint(x: flapBottomLeftX, y: bottomY - r), control: CGPoint(x: flapBottomLeftX, y: bottomY))
				flapPath.addLine(to: CGPoint(x: flapTopLeftX, y: flapTopY + r))
				flapPath.addQuadCurve(to: CGPoint(x: flapTopLeftX + r, y: flapTopY), control: CGPoint(x: flapTopLeftX, y: flapTopY))
				flapPath.closeSubpath()

				context.fill(flapPath, with: .color(openFrontFillColor))
				context.stroke(flapPath, with: .color(strokeColor), style: strokeStyle)
			}
		}
		.frame(width: 19, height: 18)
		.accessibilityHidden(true)
	}
}

struct ArcSiteControlsIconView: View {
	let foreground: Color
	var width: CGFloat = 17
	var height: CGFloat = 16

	var body: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 4.5, style: .continuous)
				.strokeBorder(foreground, lineWidth: 1.55)
				.frame(width: width, height: height)

			Canvas { context, size in
				let topY = size.height * 0.36
				let botY = size.height * 0.64
				let leftX: CGFloat = 4.0
				let rightX = size.width - 4.0
				let stroke = StrokeStyle(lineWidth: 1.4, lineCap: .round)

				var line1 = Path()
				line1.move(to: CGPoint(x: leftX, y: topY))
				line1.addLine(to: CGPoint(x: rightX, y: topY))
				context.stroke(line1, with: .color(foreground), style: stroke)

				var line2 = Path()
				line2.move(to: CGPoint(x: leftX, y: botY))
				line2.addLine(to: CGPoint(x: rightX, y: botY))
				context.stroke(line2, with: .color(foreground), style: stroke)

				let knob1 = CGRect(x: size.width * 0.56 - 1.55, y: topY - 1.55, width: 3.1, height: 3.1)
				let knob2 = CGRect(x: size.width * 0.36 - 1.55, y: botY - 1.55, width: 3.1, height: 3.1)
				context.fill(Path(ellipseIn: knob1), with: .color(foreground))
				context.fill(Path(ellipseIn: knob2), with: .color(foreground))
			}
			.frame(width: width, height: height)
		}
		.accessibilityHidden(true)
	}
}

struct SidebarSplitPreviewSegmentView: View {
	let colors: BrowserColors

	var body: some View {
		RoundedRectangle(cornerRadius: max(6, SidebarAppearance.rowRadius - 2), style: .continuous)
			.fill(SidebarAppearance.splitDropSlotFill(colors: colors))
			.overlay(
				RoundedRectangle(cornerRadius: max(6, SidebarAppearance.rowRadius - 2), style: .continuous)
					.strokeBorder(
						SidebarAppearance.splitDropSlotBorder(colors: colors),
						lineWidth: 0.75
					)
			)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.allowsHitTesting(false)
			.accessibilityHidden(true)
	}
}

final class SidebarMiddleClickTargetView: NSView {
	var itemID: UUID
	var supportsMiddleClick: Bool
	var isDraggable: Bool
	var isLiveSidebarItem: Bool
	var onMiddleClick: () -> Void

	init(
		itemID: UUID,
		supportsMiddleClick: Bool = true,
		isDraggable: Bool = true,
		isLiveSidebarItem: Bool = true,
		onMiddleClick: @escaping () -> Void
	) {
		self.itemID = itemID
		self.supportsMiddleClick = supportsMiddleClick
		self.isDraggable = isDraggable
		self.isLiveSidebarItem = isLiveSidebarItem
		self.onMiddleClick = onMiddleClick
		super.init(frame: .zero)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}
}

struct SidebarMiddleClickTarget: NSViewRepresentable {
	let itemID: UUID
	var supportsMiddleClick: Bool = true
	var isDraggable: Bool = true
	var isLiveSidebarItem: Bool = true
	let onMiddleClick: () -> Void

	func makeNSView(context: Context) -> SidebarMiddleClickTargetView {
		SidebarMiddleClickTargetView(
			itemID: itemID,
			supportsMiddleClick: supportsMiddleClick,
			isDraggable: isDraggable,
			isLiveSidebarItem: isLiveSidebarItem,
			onMiddleClick: onMiddleClick
		)
	}

	func updateNSView(_ nsView: SidebarMiddleClickTargetView, context: Context) {
		nsView.itemID = itemID
		nsView.supportsMiddleClick = supportsMiddleClick
		nsView.isDraggable = isDraggable
		nsView.isLiveSidebarItem = isLiveSidebarItem
		nsView.onMiddleClick = onMiddleClick
	}
}

final class SidebarNoDragRegionView: NSView {
	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}
}

struct SidebarNoDragRegion: NSViewRepresentable {
	func makeNSView(context: Context) -> SidebarNoDragRegionView {
		SidebarNoDragRegionView(frame: .zero)
	}

	func updateNSView(_ nsView: SidebarNoDragRegionView, context: Context) {}
}

enum SidebarSpaceMenuIconImage {
	static func image(for space: SidebarSpaceItem) -> NSImage {
		let trimmed = space.iconName.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty {
			if let custom = ArcCustomSpaceIcon.resolved(from: trimmed) {
				return custom.renderTemplateNSImage(pointSize: 14)
			}
			if ArcSpaceIconGlyphRenderer.hasDedicatedVectorGlyph(for: trimmed),
			   let vectorImage = ArcSpaceIconGlyphRenderer.renderTemplateNSImage(for: trimmed, pointSize: 14) {
				return vectorImage
			}
			if let symbol = NSImage(systemSymbolName: trimmed, accessibilityDescription: space.name) {
				let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
				let configured = symbol.withSymbolConfiguration(config) ?? symbol
				configured.isTemplate = true
				return configured
			}
			return renderEmojiImage(trimmed)
		}
		return renderThemeDotImage(for: space.theme)
	}

	private static func renderEmojiImage(_ text: String) -> NSImage {
		let size = NSSize(width: 16, height: 16)
		let image = NSImage(size: size, flipped: false) { rect in
			let font = NSFont.systemFont(ofSize: 12.5)
			let attrs: [NSAttributedString.Key: Any] = [.font: font]
			let attributed = NSAttributedString(string: text, attributes: attrs)
			let textSize = attributed.size()
			let drawPoint = NSPoint(
				x: (rect.width - textSize.width) / 2,
				y: (rect.height - textSize.height) / 2
			)
			attributed.draw(at: drawPoint)
			return true
		}
		image.isTemplate = false
		return image
	}

	private static func renderThemeDotImage(for theme: SpaceTheme) -> NSImage {
		let size = NSSize(width: 16, height: 16)
		let dotColor: NSColor
		if let first = theme.colors.first {
			dotColor = NSColor(srgbRed: first.red, green: first.green, blue: first.blue, alpha: 1.0)
		} else {
			dotColor = NSColor(srgbRed: 0.86, green: 0.86, blue: 0.88, alpha: 1.0)
		}
		let image = NSImage(size: size, flipped: false) { rect in
			let diameter: CGFloat = 11
			let dotRect = NSRect(
				x: (rect.width - diameter) / 2,
				y: (rect.height - diameter) / 2,
				width: diameter,
				height: diameter
			)
			dotColor.setFill()
			NSBezierPath(ovalIn: dotRect).fill()
			NSColor.black.withAlphaComponent(0.12).setStroke()
			let strokePath = NSBezierPath(ovalIn: dotRect.insetBy(dx: 0.35, dy: 0.35))
			strokePath.lineWidth = 0.7
			strokePath.stroke()
			return true
		}
		image.isTemplate = false
		return image
	}
}

struct SidebarMoveToSpaceMenuEntries: View {
	let spaces: [SidebarSpaceItem]
	let currentSpaceID: UUID?
	let onSelectSpace: (UUID) -> Void
	let onNewSpace: () -> Void

	var body: some View {
		ForEach(spaces) { space in
			Toggle(
				isOn: Binding(
					get: { space.id == currentSpaceID },
					set: { _ in
						if space.id != currentSpaceID {
							onSelectSpace(space.id)
						}
					}
				)
			) {
				Label {
					Text(space.name)
				} icon: {
					Image(nsImage: SidebarSpaceMenuIconImage.image(for: space))
				}
			}
		}
		Divider()
		Button("New Space…") {
			onNewSpace()
		}
	}
}

enum SidebarTabMenuIconImage {
	static func image(for node: SidebarTreeNode) -> NSImage {
		if let iconName = node.iconName?.trimmingCharacters(in: .whitespacesAndNewlines),
		   !iconName.isEmpty {
			if let symbol = NSImage(systemSymbolName: iconName, accessibilityDescription: node.title) {
				let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
				let configured = symbol.withSymbolConfiguration(config) ?? symbol
				configured.isTemplate = true
				return configured
			}
			return renderEmojiImage(iconName)
		}
		if let favicon = node.favicon {
			return resizedFavicon(favicon)
		}
		if let globe = NSImage(systemSymbolName: "globe", accessibilityDescription: node.title) {
			let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
			let configured = globe.withSymbolConfiguration(config) ?? globe
			configured.isTemplate = true
			return configured
		}
		return NSImage(size: NSSize(width: 16, height: 16))
	}

	private static func resizedFavicon(_ favicon: NSImage) -> NSImage {
		let size = NSSize(width: 16, height: 16)
		let image = NSImage(size: size, flipped: false) { rect in
			NSGraphicsContext.current?.imageInterpolation = .high
			favicon.draw(in: rect.insetBy(dx: 0.5, dy: 0.5))
			return true
		}
		image.isTemplate = false
		return image
	}

	private static func renderEmojiImage(_ text: String) -> NSImage {
		let size = NSSize(width: 16, height: 16)
		let image = NSImage(size: size, flipped: false) { rect in
			let font = NSFont.systemFont(ofSize: 12.5)
			let attrs: [NSAttributedString.Key: Any] = [.font: font]
			let attributed = NSAttributedString(string: text, attributes: attrs)
			let textSize = attributed.size()
			let drawPoint = NSPoint(
				x: (rect.width - textSize.width) / 2,
				y: (rect.height - textSize.height) / 2
			)
			attributed.draw(at: drawPoint)
			return true
		}
		image.isTemplate = false
		return image
	}
}

struct SidebarTabMoveToMenu: View {
	let node: SidebarTreeNode
	let model: SidebarViewModel

	private var isPinned: Bool {
		node.section == .pinned
	}

	var body: some View {
		Menu("Move to") {
			if isPinned {
				Button("Favorites") { model.promoteToFavorite(node.id) }
				Button("Today") { model.unpinItem(node.id) }
				let isNested = model.isItemNestedInFolder(node.id)
				let folders = model.availableMoveTargetFolders(excluding: node.id)
				if isNested || !folders.isEmpty {
					Divider()
					if isNested {
						Button("Top Level") {
							if let spaceID = model.snapshot.activeSpaceID {
								model.moveItem(node.id, toSpace: spaceID, section: .pinned, parentFolderID: nil)
							}
						}
					}
					ForEach(folders) { folder in
						Button(folder.title.isEmpty ? "Folder" : folder.title) {
							model.pinItem(node.id, parentFolderID: folder.id)
						}
					}
				}
				let spaces = model.sameProfileSpaces()
				if !spaces.isEmpty {
					Divider()
					SidebarMoveToSpaceMenuEntries(
						spaces: spaces,
						currentSpaceID: model.snapshot.activeSpaceID,
						onSelectSpace: { spaceID in
							model.moveItem(node.id, toSpace: spaceID, section: .pinned)
						},
						onNewSpace: {
							model.beginCreateSpace()
						}
					)
				}
			} else {
				Button("Favorites") { model.promoteToFavorite(node.id) }
				Button("Pinned") { model.pinItem(node.id) }
				let folders = model.availableMoveTargetFolders(excluding: node.id)
				if !folders.isEmpty {
					Divider()
					ForEach(folders) { folder in
						Button(folder.title.isEmpty ? "Folder" : folder.title) {
							model.pinItem(node.id, parentFolderID: folder.id)
						}
					}
				}
				let spaces = model.sameProfileSpaces()
				if !spaces.isEmpty {
					Divider()
					SidebarMoveToSpaceMenuEntries(
						spaces: spaces,
						currentSpaceID: model.snapshot.activeSpaceID,
						onSelectSpace: { spaceID in
							model.moveItem(node.id, toSpace: spaceID, section: .today)
						},
						onNewSpace: {
							model.beginCreateSpace()
						}
					)
				}
			}
		}
	}
}

struct SidebarSplitPaneSubmenuContent: View {
	let pane: SidebarTreeNode
	let model: SidebarViewModel
	let onChangeIcon: () -> Void
	let onRename: () -> Void
	let onEditPinnedURL: () -> Void

	private var isPinned: Bool {
		pane.section == .pinned
	}

	private var canMute: Bool {
		pane.isLive && (pane.isAudible || pane.isMuted)
	}

	private var paneURLString: String {
		pane.urlString ?? pane.anchorURL ?? ""
	}

	var body: some View {
		Button("Separate from Split View") {
			model.removeFromSplit(pane.id)
		}
		if isPinned && pane.isAwayFromAnchor {
			Button("Back to Pinned URL") { model.resetToAnchor(pane.id) }
		}
		Divider()

		Button("Copy Link") { model.copyItemLink(pane.id) }
			.disabled(SidebarHeaderView.isBlankOrEmptyURL(paneURLString))
		Button("Copy URL as Markdown") { model.copyItemLinkAsMarkdown(pane.id) }
			.disabled(SidebarHeaderView.isBlankOrEmptyURL(paneURLString))
		SidebarShareMenu(urlString: paneURLString)
		Divider()

		Button("Change Icon…") { onChangeIcon() }
		Button("Rename…") { onRename() }
		Button(pane.isMuted ? "Unmute" : "Mute") {
			model.toggleMute(pane.id)
		}
		.disabled(!canMute)

		if isPinned {
			SidebarEditPinnedPageMenu(
				isAwayFromAnchor: pane.isAwayFromAnchor,
				onReplaceWithCurrent: { model.replaceAnchorURL(pane.id) },
				onEdit: onEditPinnedURL
			)
		}

		Divider()
		SidebarTabMoveToMenu(node: pane, model: model)
		Divider()

		if pane.isLive && !pane.isSleeping {
			Button("Sleep Tab") { model.sleepItem(pane.id) }
		}

		if isPinned {
			if pane.isLive {
				Button("Close Tab") { model.closeItem(id: pane.id) }
			}
			Button("Remove Pin") { model.removePinnedItem(pane.id) }
		} else {
			Button("Archive Tab") { model.closeItem(id: pane.id) }
		}
	}
}

struct SidebarSplitGroupContextMenuContent: View {
	let groupID: UUID
	let groupNodes: [SidebarTreeNode]
	let clickedNode: SidebarTreeNode
	let model: SidebarViewModel
	let onChangeIcon: (SidebarTreeNode) -> Void
	let onRename: (SidebarTreeNode) -> Void
	let onEditPinnedURL: (SidebarTreeNode) -> Void

	static func orientationMenuTitle(for orientation: SplitOrientation) -> String {
		orientation == .horizontal
			? "Convert to Vertical Split View"
			: "Convert to Horizontal Split View"
	}

	private var orientation: SplitOrientation {
		model.splitOrientation(for: groupID)
	}

	private var shareURLs: [URL] {
		SidebarSplitShareHelper.shareableURLs(for: groupNodes)
	}

	private var isPinned: Bool {
		clickedNode.section == .pinned
	}

	private var trailingGroupNodeID: UUID {
		groupNodes.last?.id ?? clickedNode.id
	}

	var body: some View {
		Button("Share Split View…") {
			SidebarSplitShareHelper.presentSharePicker(for: shareURLs)
		}
		.disabled(shareURLs.isEmpty)

		Divider()

		Button("Separate All Tabs") {
			model.unsplitGroup(groupID)
		}

		Button("Add Tab…") {
			model.selectItem(id: clickedNode.id)
			model.perform(.newSplit)
		}
		.disabled(groupNodes.count >= SplitGroupRecord.maxPaneCount)

		Button(Self.orientationMenuTitle(for: orientation)) {
			model.toggleSplitOrientation(groupID)
		}

		Divider()

		Button("Tab Options") {}
			.disabled(true)

		ForEach(groupNodes) { pane in
			Menu {
				SidebarSplitPaneSubmenuContent(
					pane: pane,
					model: model,
					onChangeIcon: { onChangeIcon(pane) },
					onRename: { onRename(pane) },
					onEditPinnedURL: { onEditPinnedURL(pane) }
				)
			} label: {
				Label {
					Text(pane.title.isEmpty ? "New Tab" : pane.title)
				} icon: {
					Image(nsImage: SidebarTabMenuIconImage.image(for: pane))
				}
			}
		}

		Divider()

		Button("Change Icon…") {
			onChangeIcon(clickedNode)
		}
		Button("Rename…") {
			onRename(clickedNode)
		}

		Divider()

		Button("Duplicate") {
			model.duplicateItem(clickedNode.id)
		}
		SidebarTabMoveToMenu(node: clickedNode, model: model)

		Divider()

		if clickedNode.isLive && !clickedNode.isSleeping {
			Button("Sleep Tab") { model.sleepItem(clickedNode.id) }
		}

		if isPinned {
			if clickedNode.isLive {
				Button("Close Tab") { model.closeItem(id: clickedNode.id) }
			}
			Button("Remove Pin") { model.removePinnedItem(clickedNode.id) }
		} else {
			Button("Archive Tab") { model.closeItem(id: clickedNode.id) }
			Button("Archive Other Tabs") { model.archiveOtherTabs(clickedNode.id) }
				.disabled(!model.hasOtherTodayTabs(clickedNode.id))
			Button("Archive Tabs Above") { model.archiveTabsAbove(groupNodes.first?.id ?? clickedNode.id) }
				.disabled(!model.hasTodayTabsAbove(groupNodes.first?.id ?? clickedNode.id))
			Button("Archive Tabs Below") { model.archiveTabsBelow(trailingGroupNodeID) }
				.disabled(!model.hasTodayTabsBelow(trailingGroupNodeID))
		}
	}
}

struct SidebarTabContextMenuContent: View {
	let node: SidebarTreeNode
	let model: SidebarViewModel
	let splitGroupID: UUID?
	let splitPaneCount: Int
	let onChangeIcon: () -> Void
	let onRename: () -> Void
	let onEditPinnedURL: () -> Void

	private var isPinned: Bool {
		node.section == .pinned
	}

	private var canMute: Bool {
		node.isLive && (node.isAudible || node.isMuted)
	}

	private var itemURLString: String {
		node.urlString ?? node.anchorURL ?? ""
	}

	var body: some View {
		if let splitGroupID {
			Button("Separate from Split View") {
				model.removeFromSplit(node.id)
			}
			Button("Separate All Tabs") {
				model.unsplitGroup(splitGroupID)
			}
			if splitPaneCount < SplitGroupRecord.maxPaneCount {
				Button("Add Tab…") {
					model.selectItem(id: node.id)
					model.perform(.newSplit)
				}
			}
			Divider()
		}

		if isPinned && node.isAwayFromAnchor {
			Button("Back to Pinned URL") { model.resetToAnchor(node.id) }
			Divider()
		}

		Button("Copy Link") { model.copyItemLink(node.id) }
			.disabled(SidebarHeaderView.isBlankOrEmptyURL(itemURLString))
		Button("Copy URL as Markdown") { model.copyItemLinkAsMarkdown(node.id) }
			.disabled(SidebarHeaderView.isBlankOrEmptyURL(itemURLString))
		SidebarShareMenu(urlString: itemURLString)
		Divider()

		Button("Change Icon…") {
			onChangeIcon()
		}
		Button("Rename…") {
			onRename()
		}
		Button(node.isMuted ? "Unmute" : "Mute") {
			model.toggleMute(node.id)
		}
		.disabled(!canMute)

		if isPinned {
			SidebarEditPinnedPageMenu(
				isAwayFromAnchor: node.isAwayFromAnchor,
				onReplaceWithCurrent: { model.replaceAnchorURL(node.id) },
				onEdit: onEditPinnedURL
			)
		}

		Divider()

		if splitGroupID == nil {
			Button(model.snapshot.activeItemID == node.id ? "Add Split View" : "Open in Split View") {
				model.openInSplitView(node.id)
			}
			.disabled(!model.canOpenInSplitView(node.id))
		}
		Button("Duplicate") { model.duplicateItem(node.id) }

		SidebarTabMoveToMenu(node: node, model: model)

		Divider()

		if node.isLive && !node.isSleeping {
			Button("Sleep Tab") { model.sleepItem(node.id) }
		}

		if isPinned {
			if node.isLive {
				Button("Close Tab") { model.closeItem(id: node.id) }
			}
			Button("Remove Pin") { model.removePinnedItem(node.id) }
		} else {
			Button("Archive Tab") { model.closeItem(id: node.id) }
			Button("Archive Other Tabs") { model.archiveOtherTabs(node.id) }
				.disabled(!model.hasOtherTodayTabs(node.id))
			Button("Archive Tabs Above") { model.archiveTabsAbove(node.id) }
				.disabled(!model.hasTodayTabsAbove(node.id))
			Button("Archive Tabs Below") { model.archiveTabsBelow(node.id) }
				.disabled(!model.hasTodayTabsBelow(node.id))
		}
	}
}
