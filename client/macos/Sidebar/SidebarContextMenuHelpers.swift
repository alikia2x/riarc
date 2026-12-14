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

struct SidebarShareMenu: View {
	let urlString: String?

	private var shareURL: URL? {
		SidebarSplitShareHelper.shareableURL(for: urlString)
	}

	var body: some View {
		if let url = shareURL {
			ShareLink("Share", item: url)
		} else {
			Menu("Share") {
				Text("No Shareable Link")
			}
			.disabled(true)
		}
	}
}

struct SidebarEditPinnedURLPopover: View {
	@Binding var draftURL: String
	@Binding var isPresented: Bool
	let onCommit: (String) -> Void
	@FocusState private var focused: Bool

	private var trimmed: String {
		draftURL.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text("Edit Pinned URL")
				.font(.system(size: 12, weight: .semibold))
			TextField("https://example.com", text: $draftURL)
				.textFieldStyle(.roundedBorder)
				.frame(width: 240)
				.focused($focused)
				.onSubmit { commit() }
			HStack {
				Spacer()
				Button("Cancel") { isPresented = false }
				Button("Save") { commit() }
					.disabled(trimmed.isEmpty)
					.keyboardShortcut(.defaultAction)
			}
		}
		.padding(10)
		.onAppear {
			DispatchQueue.main.async {
				focused = true
			}
		}
	}

	private func commit() {
		guard !trimmed.isEmpty else { return }
		isPresented = false
		onCommit(trimmed)
	}
}

struct ArcFolderIconView: View {
	let isOpen: Bool
	let colors: BrowserColors
	let tintColor: NSColor?

	private var strokeColor: Color {
		if let tintColor {
			return Color(nsColor: tintColor)
		}
		return colors.isDark
			? Color.white.opacity(0.76)
			: Color.black.opacity(0.56)
	}

	private var paperFillColor: Color {
		if let tintColor {
			return Color(nsColor: tintColor).opacity(colors.isDark ? 0.34 : 0.22)
		}
		return colors.isDark
			? Color.white.opacity(0.22)
			: Color.white.opacity(0.92)
	}

	private var backTabFillColor: Color {
		if let tintColor {
			return Color(nsColor: tintColor).opacity(colors.isDark ? 0.45 : 0.35)
		}
		return colors.isDark
			? Color.white.opacity(0.14)
			: Color.black.opacity(0.12)
	}

	var body: some View {
		Canvas { context, size in
			let w = size.width
			let h = size.height
			if isOpen {
				var backPath = Path()
				let topY = h * 0.14
				let tabRightX = w * 0.42
				let shoulderY = h * 0.27
				let bottomY = h * 0.86
				backPath.move(to: CGPoint(x: w * 0.08, y: bottomY))
				backPath.addLine(to: CGPoint(x: w * 0.08, y: topY + 1.5))
				backPath.addQuadCurve(to: CGPoint(x: w * 0.08 + 1.5, y: topY), control: CGPoint(x: w * 0.08, y: topY))
				backPath.addLine(to: CGPoint(x: tabRightX - 1.5, y: topY))
				backPath.addQuadCurve(to: CGPoint(x: tabRightX + 0.5, y: topY + 1.0), control: CGPoint(x: tabRightX, y: topY))
				backPath.addLine(to: CGPoint(x: w * 0.50, y: shoulderY))
				backPath.addLine(to: CGPoint(x: w * 0.80, y: shoulderY))
				backPath.addQuadCurve(to: CGPoint(x: w * 0.86, y: shoulderY + 1.8), control: CGPoint(x: w * 0.86, y: shoulderY))
				backPath.addLine(to: CGPoint(x: w * 0.86, y: bottomY))
				backPath.closeSubpath()

				context.fill(backPath, with: .color(backTabFillColor))
				context.stroke(backPath, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))

				var flapPath = Path()
				let flapTopY = h * 0.40
				flapPath.move(to: CGPoint(x: w * 0.20, y: flapTopY))
				flapPath.addLine(to: CGPoint(x: w * 0.92, y: flapTopY))
				flapPath.addQuadCurve(to: CGPoint(x: w * 0.95, y: flapTopY + 2.0), control: CGPoint(x: w * 0.96, y: flapTopY))
				flapPath.addLine(to: CGPoint(x: w * 0.86, y: bottomY - 1.5))
				flapPath.addQuadCurve(to: CGPoint(x: w * 0.82, y: bottomY), control: CGPoint(x: w * 0.85, y: bottomY))
				flapPath.addLine(to: CGPoint(x: w * 0.13, y: bottomY))
				flapPath.addQuadCurve(to: CGPoint(x: w * 0.09, y: bottomY - 1.8), control: CGPoint(x: w * 0.08, y: bottomY))
				flapPath.addLine(to: CGPoint(x: w * 0.17, y: flapTopY + 1.8))
				flapPath.addQuadCurve(to: CGPoint(x: w * 0.20, y: flapTopY), control: CGPoint(x: w * 0.175, y: flapTopY))
				flapPath.closeSubpath()

				context.fill(flapPath, with: .color(paperFillColor))
				context.stroke(flapPath, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
			} else {
				var tabPath = Path()
				let topY = h * 0.14
				let bodyTopY = h * 0.29
				let bottomY = h * 0.86
				let leftX = w * 0.08
				let rightX = w * 0.92
				tabPath.move(to: CGPoint(x: leftX, y: bodyTopY + 1))
				tabPath.addLine(to: CGPoint(x: leftX, y: topY + 1.6))
				tabPath.addQuadCurve(to: CGPoint(x: leftX + 1.6, y: topY), control: CGPoint(x: leftX, y: topY))
				tabPath.addLine(to: CGPoint(x: w * 0.41, y: topY))
				tabPath.addQuadCurve(to: CGPoint(x: w * 0.46, y: topY + 1.2), control: CGPoint(x: w * 0.44, y: topY))
				tabPath.addLine(to: CGPoint(x: w * 0.54, y: bodyTopY))
				tabPath.addLine(to: CGPoint(x: rightX - 1.8, y: bodyTopY))
				tabPath.addQuadCurve(to: CGPoint(x: rightX, y: bodyTopY + 1.8), control: CGPoint(x: rightX, y: bodyTopY))
				tabPath.addLine(to: CGPoint(x: rightX, y: bottomY - 1.8))
				tabPath.addQuadCurve(to: CGPoint(x: rightX - 1.8, y: bottomY), control: CGPoint(x: rightX, y: bottomY))
				tabPath.addLine(to: CGPoint(x: leftX + 1.8, y: bottomY))
				tabPath.addQuadCurve(to: CGPoint(x: leftX, y: bottomY - 1.8), control: CGPoint(x: leftX, y: bottomY))
				tabPath.closeSubpath()

				context.fill(tabPath, with: .color(backTabFillColor))

				let bodyRect = CGRect(
					x: leftX,
					y: bodyTopY + 0.5,
					width: rightX - leftX,
					height: bottomY - (bodyTopY + 0.5)
				)
				let bodyPath = Path(roundedRect: bodyRect, cornerRadius: 2.0)
				context.fill(bodyPath, with: .color(paperFillColor))
				context.stroke(tabPath, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))

				var crease = Path()
				crease.move(to: CGPoint(x: leftX + 0.5, y: bodyTopY + 0.5))
				crease.addLine(to: CGPoint(x: rightX - 0.5, y: bodyTopY + 0.5))
				context.stroke(crease, with: .color(strokeColor.opacity(0.65)), lineWidth: 0.9)
			}
		}
		.frame(width: 17, height: 15)
		.accessibilityHidden(true)
	}
}

struct ArcSiteControlsIconView: View {
	let foreground: Color

	var body: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 4, style: .continuous)
				.strokeBorder(foreground, lineWidth: 1.2)
				.frame(width: 16, height: 14)

			Canvas { context, size in
				let topY = size.height * 0.36
				let botY = size.height * 0.64
				let leftX: CGFloat = 3.5
				let rightX = size.width - 3.5
				let stroke = StrokeStyle(lineWidth: 1.1, lineCap: .round)

				var line1 = Path()
				line1.move(to: CGPoint(x: leftX, y: topY))
				line1.addLine(to: CGPoint(x: rightX, y: topY))
				context.stroke(line1, with: .color(foreground), style: stroke)

				var line2 = Path()
				line2.move(to: CGPoint(x: leftX, y: botY))
				line2.addLine(to: CGPoint(x: rightX, y: botY))
				context.stroke(line2, with: .color(foreground), style: stroke)

				let knob1 = CGRect(x: size.width * 0.54 - 1.35, y: topY - 1.35, width: 2.7, height: 2.7)
				let knob2 = CGRect(x: size.width * 0.36 - 1.35, y: botY - 1.35, width: 2.7, height: 2.7)
				context.fill(Path(ellipseIn: knob1), with: .color(foreground))
				context.fill(Path(ellipseIn: knob2), with: .color(foreground))
			}
			.frame(width: 16, height: 14)
		}
		.accessibilityHidden(true)
	}
}

struct SidebarDragPreviewTile: View {
	let favicon: NSImage?
	let customIconName: String?
	let fallbackTitle: String
	let isFavoriteStyle: Bool
	let colors: BrowserColors

	private var monogram: String {
		let trimmed = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.first.map { String($0).uppercased() } ?? "•"
	}

	var body: some View {
		ZStack {
			if let customIconName, !customIconName.isEmpty {
				SidebarSpaceIconView(
					iconName: customIconName,
					size: isFavoriteStyle ? 17 : 15,
					weight: .medium,
					color: Color(nsColor: colors.isDark ? colors.activeTabText : colors.text)
				)
			} else if let favicon {
				Image(nsImage: favicon)
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.frame(width: isFavoriteStyle ? 20 : 18, height: isFavoriteStyle ? 20 : 18)
			} else {
				Text(monogram)
					.font(.system(size: 14, weight: .semibold, design: .rounded))
					.foregroundColor(Color(nsColor: colors.isDark ? colors.activeTabText : colors.text))
			}
		}
		.frame(width: isFavoriteStyle ? 68 : 48, height: 48)
		.background(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.fill(
					colors.isDark
						? Color(white: 0.78, opacity: 0.72)
						: Color.white.opacity(0.92)
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.strokeBorder(
					isFavoriteStyle
						? Color.accentColor.opacity(0.45)
						: Color.white.opacity(colors.isDark ? 0.35 : 0.65),
					lineWidth: isFavoriteStyle ? 1.5 : 1.0
				)
		)
		.shadow(color: Color.black.opacity(colors.isDark ? 0.32 : 0.16), radius: 8, x: 0, y: 3)
	}
}

struct SidebarDragPreviewPill: View {
	let favicon: NSImage?
	let customIconName: String?
	let title: String
	let colors: BrowserColors

	var body: some View {
		HStack(spacing: 8) {
			if let customIconName, !customIconName.isEmpty {
				SidebarSpaceIconView(
					iconName: customIconName,
					size: 13.5,
					weight: .medium,
					color: Color(nsColor: colors.isDark ? colors.activeTabSecondaryText : colors.tabIcon)
				)
				.frame(width: 16, height: 16)
			} else {
				SidebarFavicon(
					image: favicon,
					fallback: "globe",
					tint: colors.isDark ? colors.activeTabSecondaryText : colors.tabIcon
				)
			}

			Text(title.isEmpty ? "New Tab" : title)
				.font(.system(size: 13, weight: .medium))
				.foregroundColor(Color(nsColor: colors.isDark ? colors.activeTabText : colors.text))
				.lineLimit(1)
				.truncationMode(.tail)

			Spacer(minLength: 4)

			Image(systemName: "xmark")
				.font(.system(size: 10, weight: .medium))
				.foregroundColor(Color(nsColor: colors.isDark ? colors.activeTabSecondaryText : colors.closeIcon))
		}
		.padding(.horizontal, 10)
		.frame(width: 212, height: SidebarAppearance.rowHeight)
		.background(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius, style: .continuous)
				.fill(
					colors.isDark
						? Color(white: 0.24, opacity: 0.92)
						: Color.white.opacity(0.94)
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: SidebarAppearance.rowRadius, style: .continuous)
				.strokeBorder(
					colors.isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.10),
					lineWidth: 0.75
				)
		)
		.shadow(color: Color.black.opacity(colors.isDark ? 0.34 : 0.14), radius: 8, x: 0, y: 3)
	}
}

struct SidebarTransparentDragPreview: View {
	var body: some View {
		Color.black.opacity(0.001)
			.frame(width: 1, height: 1)
			.accessibilityHidden(true)
	}
}

struct SidebarMorphingDragPreviewMetrics: Equatable {
	let width: CGFloat
	let height: CGFloat
	let cornerRadius: CGFloat
}

struct SidebarMorphingDragOverlayView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	static func metrics(
		for style: SidebarDragPreviewStyle,
		sidebarWidth: CGFloat,
		favoriteCount: Int,
		isDraggedFavorite: Bool
	) -> SidebarMorphingDragPreviewMetrics {
		let clampedSidebarWidth = max(160, sidebarWidth)
		switch style {
		case .tabPill:
			return SidebarMorphingDragPreviewMetrics(
				width: min(max(148, clampedSidebarWidth - 20), 216),
				height: SidebarAppearance.rowHeight,
				cornerRadius: SidebarAppearance.rowRadius
			)
		case .favoriteTile:
			let gridWidth = max(1, clampedSidebarWidth - SidebarFavoritesGridView.horizontalPadding * 2)
			let slotCount = max(1, favoriteCount + (isDraggedFavorite ? 0 : 1))
			let columns = favoriteCount == 0
				? SidebarFavoritesGridView.columnCount(for: gridWidth)
				: SidebarFavoritesGridView.columnCount(for: slotCount, containerWidth: gridWidth)
			let spacing = SidebarAppearance.favoriteGridSpacing
			let rawTileWidth = (gridWidth - CGFloat(max(0, columns - 1)) * spacing) / CGFloat(max(1, columns))
			let maxPreviewWidth: CGFloat = favoriteCount == 0 ? 78 : gridWidth
			return SidebarMorphingDragPreviewMetrics(
				width: max(48, min(maxPreviewWidth, rawTileWidth)),
				height: SidebarAppearance.favoriteTileHeight,
				cornerRadius: SidebarAppearance.favoriteTileRadius
			)
		case .splitHalf:
			return SidebarMorphingDragPreviewMetrics(
				width: max(94, (clampedSidebarWidth - 22) / 2),
				height: SidebarAppearance.rowHeight - 2,
				cornerRadius: max(6, SidebarAppearance.rowRadius - 2)
			)
		}
	}

	var body: some View {
		GeometryReader { geometry in
			if model.hasActiveDrag,
			   model.isDraggedItemTab,
			   let metadata = model.draggedItemPreviewMetadata,
			   let pointer = model.dragPointerInSidebar {
				let style = model.activeDragPreviewStyle
				let isDraggedFavorite = model.draggedItemID.flatMap { model.favorite(for: $0) } != nil
				let box = Self.metrics(
					for: style,
					sidebarWidth: geometry.size.width,
					favoriteCount: model.favorites.count,
					isDraggedFavorite: isDraggedFavorite
				)
				let monogram = metadata.title.trimmingCharacters(in: .whitespacesAndNewlines)
					.first.map { String($0).uppercased() } ?? "•"

				overlayCard(
					style: style,
					box: box,
					metadata: metadata,
					monogram: monogram
				)
				.animation(
					reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82),
					value: style
				)
				.position(x: pointer.x, y: pointer.y)
				.animation(nil, value: pointer)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	private func fillColor(for style: SidebarDragPreviewStyle) -> Color {
		if style == .favoriteTile {
			return colors.isDark ? Color(white: 0.42, opacity: 0.90) : Color.white.opacity(0.95)
		}
		return colors.isDark ? Color(white: 0.25, opacity: 0.92) : Color.white.opacity(0.94)
	}

	private func borderColor(for style: SidebarDragPreviewStyle) -> Color {
		switch style {
		case .favoriteTile:
			return colors.isDark ? Color.white.opacity(0.30) : Color.accentColor.opacity(0.36)
		case .splitHalf:
			return SidebarAppearance.focusRingColor(for: activeTheme).opacity(0.45)
		case .tabPill:
			return colors.isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.10)
		}
	}

	@ViewBuilder
	private func overlayCard(
		style: SidebarDragPreviewStyle,
		box: SidebarMorphingDragPreviewMetrics,
		metadata: (favicon: NSImage?, iconName: String?, title: String),
		monogram: String
	) -> some View {
		ZStack {
			if style == .favoriteTile {
				favoriteTileContent(metadata: metadata, monogram: monogram)
					.transition(.scale(scale: 0.85).combined(with: .opacity))
			} else {
				pillContent(style: style, metadata: metadata)
					.transition(.opacity)
			}
		}
		.frame(width: box.width, height: box.height)
		.background(
			RoundedRectangle(cornerRadius: box.cornerRadius, style: .continuous)
				.fill(fillColor(for: style))
		)
		.overlay(
			RoundedRectangle(cornerRadius: box.cornerRadius, style: .continuous)
				.strokeBorder(borderColor(for: style), lineWidth: style == .tabPill ? 0.75 : 1.15)
		)
		.shadow(
			color: Color.black.opacity(colors.isDark ? 0.36 : 0.16),
			radius: style == .favoriteTile ? 10 : 8,
			x: 0,
			y: 3
		)
	}

	@ViewBuilder
	private func favoriteTileContent(
		metadata: (favicon: NSImage?, iconName: String?, title: String),
		monogram: String
	) -> some View {
		let inkColor = Color(nsColor: colors.isDark ? colors.activeTabText : colors.text)
		if let customIcon = metadata.iconName, !customIcon.isEmpty {
			SidebarSpaceIconView(
				iconName: customIcon,
				size: 17,
				weight: .medium,
				color: inkColor
			)
		} else if let favicon = metadata.favicon {
			Image(nsImage: favicon)
				.renderingMode(.original)
				.resizable()
				.interpolation(.high)
				.scaledToFit()
				.frame(width: 19, height: 19)
		} else {
			Text(monogram)
				.font(.system(size: 14, weight: .semibold, design: .rounded))
				.foregroundColor(inkColor)
		}
	}

	@ViewBuilder
	private func pillContent(
		style: SidebarDragPreviewStyle,
		metadata: (favicon: NSImage?, iconName: String?, title: String)
	) -> some View {
		let iconTint = colors.isDark ? colors.activeTabSecondaryText : colors.tabIcon
		let textColor = Color(nsColor: colors.isDark ? colors.activeTabText : colors.text)
		let closeTint = Color(nsColor: colors.isDark ? colors.activeTabSecondaryText : colors.closeIcon)

		HStack(spacing: style == .splitHalf ? 6 : 8) {
			if let customIcon = metadata.iconName, !customIcon.isEmpty {
				SidebarSpaceIconView(
					iconName: customIcon,
					size: style == .splitHalf ? 13 : 13.5,
					weight: .medium,
					color: Color(nsColor: iconTint)
				)
				.frame(width: 16, height: 16)
			} else {
				SidebarFavicon(
					image: metadata.favicon,
					fallback: "globe",
					tint: iconTint
				)
			}

			Text(metadata.title.isEmpty ? "New Tab" : metadata.title)
				.font(.system(size: style == .splitHalf ? 12.5 : 13, weight: .medium))
				.foregroundColor(textColor)
				.lineLimit(1)
				.truncationMode(.tail)

			Spacer(minLength: 2)

			if style == .tabPill {
				Image(systemName: "xmark")
					.font(.system(size: 10, weight: .medium))
					.foregroundColor(closeTint)
					.transition(.opacity)
			}
		}
		.padding(.horizontal, style == .splitHalf ? 8 : 10)
	}
}

struct SidebarSplitPreviewSegmentView: View {
	let metadata: (favicon: NSImage?, iconName: String?, title: String)
	let colors: BrowserColors
	let activeTheme: SpaceTheme

	var body: some View {
		HStack(spacing: 5) {
			if let customIcon = metadata.iconName, !customIcon.isEmpty {
				SidebarSpaceIconView(
					iconName: customIcon,
					size: 13,
					weight: .medium,
					color: Color(nsColor: colors.isDark ? colors.activeTabSecondaryText : colors.tabIcon)
				)
				.frame(width: 15, height: 15)
			} else {
				SidebarFavicon(
					image: metadata.favicon,
					fallback: "globe",
					tint: colors.isDark ? colors.activeTabSecondaryText : colors.tabIcon
				)
			}

			Text(metadata.title.isEmpty ? "New Tab" : metadata.title)
				.font(.system(size: 12.5, weight: .medium))
				.foregroundColor(Color(nsColor: colors.isDark ? colors.activeTabText : colors.text))
				.lineLimit(1)
				.truncationMode(.tail)

			Spacer(minLength: 0)
		}
		.padding(.horizontal, 7)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(
			RoundedRectangle(cornerRadius: max(6, SidebarAppearance.rowRadius - 2), style: .continuous)
				.fill(
					colors.isDark
						? Color.white.opacity(0.18)
						: Color.white.opacity(0.84)
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: max(6, SidebarAppearance.rowRadius - 2), style: .continuous)
				.strokeBorder(
					SidebarAppearance.focusRingColor(for: activeTheme).opacity(0.45),
					lineWidth: 1
				)
		)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

final class SidebarMiddleClickTargetView: NSView {
	var itemID: UUID
	var onMiddleClick: () -> Void

	init(itemID: UUID, onMiddleClick: @escaping () -> Void) {
		self.itemID = itemID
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
	let onMiddleClick: () -> Void

	func makeNSView(context: Context) -> SidebarMiddleClickTargetView {
		SidebarMiddleClickTargetView(itemID: itemID, onMiddleClick: onMiddleClick)
	}

	func updateNSView(_ nsView: SidebarMiddleClickTargetView, context: Context) {
		nsView.itemID = itemID
		nsView.onMiddleClick = onMiddleClick
	}
}

enum SidebarSpaceMenuIconImage {
	static func image(for space: SidebarSpaceItem) -> NSImage {
		let trimmed = space.iconName.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty {
			if let symbol = NSImage(systemSymbolName: trimmed, accessibilityDescription: space.name) {
				let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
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
		Divider()

		SidebarShareMenu(urlString: paneURLString)
		Button("Copy Link") { model.copyItemLink(pane.id) }
			.disabled(SidebarHeaderView.isBlankOrEmptyURL(paneURLString))
		Button("Copy Link as Markdown") { model.copyItemLinkAsMarkdown(pane.id) }
			.disabled(SidebarHeaderView.isBlankOrEmptyURL(paneURLString))
		Divider()

		Button("Change Icon…") { onChangeIcon() }
		Button("Rename…") { onRename() }
		Button(pane.isMuted ? "Unmute" : "Mute") {
			model.toggleMute(pane.id)
		}
		.disabled(!canMute)

		if isPinned {
			Menu("Edit Pinned Page") {
				Button("Edit Pinned URL…") { onEditPinnedURL() }
				Button("Reset to Pinned URL") { model.resetToAnchor(pane.id) }
					.disabled(!pane.isAwayFromAnchor || pane.anchorURL == nil || pane.anchorURL?.isEmpty == true)
				Button("Replace Pinned URL") { model.replaceAnchorURL(pane.id) }
					.disabled(!pane.isAwayFromAnchor)
			}
		}

		Divider()
		SidebarTabMoveToMenu(node: pane, model: model)
		Divider()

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

		if isPinned {
			if clickedNode.isLive {
				Button("Close Tab") { model.closeItem(id: clickedNode.id) }
			}
			Button("Remove Pin") { model.removePinnedItem(clickedNode.id) }
		} else {
			Button("Archive Tab") { model.closeItem(id: clickedNode.id) }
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

		Button("Copy Link") { model.copyItemLink(node.id) }
			.disabled(SidebarHeaderView.isBlankOrEmptyURL(itemURLString))
		Button("Copy Link as Markdown") { model.copyItemLinkAsMarkdown(node.id) }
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
			Menu("Edit Pinned Page") {
				Button("Edit Pinned URL…") {
					onEditPinnedURL()
				}
				Button("Reset to Pinned URL") { model.resetToAnchor(node.id) }
					.disabled(!node.isAwayFromAnchor || node.anchorURL == nil || node.anchorURL?.isEmpty == true)
				Button("Replace Pinned URL") { model.replaceAnchorURL(node.id) }
					.disabled(!node.isAwayFromAnchor)
			}
		}

		Divider()

		if splitGroupID == nil {
			Button("Open in Split View") { model.openInSplitView(node.id) }
				.disabled(!model.canOpenInSplitView(node.id))
		}
		Button("Duplicate") { model.duplicateItem(node.id) }

		SidebarTabMoveToMenu(node: node, model: model)

		Divider()

		if isPinned {
			if node.isLive {
				Button("Close Tab") { model.closeItem(id: node.id) }
			}
			Button("Remove Pin") { model.removePinnedItem(node.id) }
		} else {
			Button("Archive Tab") { model.closeItem(id: node.id) }
			Button("Archive Tabs Below") { model.archiveTabsBelow(node.id) }
				.disabled(!model.hasTodayTabsBelow(node.id))
		}
	}
}
