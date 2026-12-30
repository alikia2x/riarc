import AppKit
import CoreGraphics
import SwiftUI

/// Original macOS Arc's curated 8x7 (56-icon) Space and Tab icon catalog and monochrome
/// CoreGraphics glyph renderer.
///
/// The ordering and visual silhouettes match Original Arc's `BaseModels.SidebarIconType`
/// (`tabAndSpacePicker`, indices 0...55: `star` through `train`) while preserving canonical
/// persisted RiArc icon tokens (`star.fill`, `arc.planet`, ..., `tram.fill`) so existing
/// SQLite databases, Arc imports, and unit tests remain fully compatible.
enum ArcSpaceIconCatalog {
	struct Entry: Identifiable, Hashable, Sendable {
		let token: String
		let arcName: String
		let title: String
		let keywords: String

		var id: String { token }

		var icon: WorkspaceIcon {
			WorkspaceIconCodec.decode(token)
		}
	}

	static let columns: Int = 8
	static let rows: Int = 7

	/// Exact 8x7 (56-icon) Original macOS Arc Space icon set in Arc's authoritative order.
	static let all: [Entry] = [
		// Row 1: star, bookmark, heart, flag, flash, triangle, medical, notifications
		Entry(token: "star.fill", arcName: "star", title: "Star", keywords: "star favorite featured"),
		Entry(token: "bookmark.fill", arcName: "bookmark", title: "Bookmark", keywords: "bookmark save read later"),
		Entry(token: "heart.fill", arcName: "heart", title: "Heart", keywords: "heart love favorite personal"),
		Entry(token: "flag.fill", arcName: "flag", title: "Flag", keywords: "flag goal milestone mark"),
		Entry(token: "bolt.fill", arcName: "flash", title: "Lightning", keywords: "bolt flash lightning fast power energy"),
		Entry(token: "triangle.fill", arcName: "triangle", title: "Triangle", keywords: "triangle shape delta"),
		Entry(token: "asterisk", arcName: "medical", title: "Asterisk", keywords: "asterisk medical star wild"),
		Entry(token: "bell.fill", arcName: "notifications", title: "Bell", keywords: "bell notifications notify alert"),

		// Row 2: bulb, shapes, grid, apps, layers, server, albums, copy
		Entry(token: "lightbulb.fill", arcName: "bulb", title: "Lightbulb", keywords: "idea bulb lightbulb insight creative"),
		Entry(token: "arc.shapes", arcName: "shapes", title: "Shapes", keywords: "shapes geometry design creative triangle circle"),
		Entry(token: "square.grid.2x2.fill", arcName: "grid", title: "Grid", keywords: "grid apps dashboard workspace"),
		Entry(token: "circle.grid.3x3.fill", arcName: "apps", title: "Apps", keywords: "apps dots grid keypad"),
		Entry(token: "square.stack.3d.up.fill", arcName: "layers", title: "Layers", keywords: "layers stack design"),
		Entry(token: "arc.database", arcName: "server", title: "Database", keywords: "database server storage sql coins"),
		Entry(token: "square.stack.fill", arcName: "albums", title: "Albums", keywords: "albums stack inbox cards collection"),
		Entry(token: "arc.copy", arcName: "copy", title: "Copy", keywords: "copy tabs stack overlap duplicate"),

		// Row 3: folder, fileTrayFull, calendar, mail, checkbox, document, book, chatBubbleEllipses
		Entry(token: "folder.fill", arcName: "folder", title: "Folder", keywords: "folder directory files"),
		Entry(token: "tray.fill", arcName: "fileTrayFull", title: "Tray", keywords: "tray inbox box files"),
		Entry(token: "calendar", arcName: "calendar", title: "Calendar", keywords: "calendar schedule date event"),
		Entry(token: "envelope.fill", arcName: "mail", title: "Mail", keywords: "mail email envelope inbox message"),
		Entry(token: "checkmark.square.fill", arcName: "checkbox", title: "Checkbox", keywords: "checkbox todo task done"),
		Entry(token: "doc.fill", arcName: "document", title: "Document", keywords: "document doc file page note"),
		Entry(token: "book.fill", arcName: "book", title: "Book", keywords: "book read library study"),
		Entry(token: "ellipsis.bubble.fill", arcName: "chatBubbleEllipses", title: "Chat", keywords: "message chat bubble sms"),

		// Row 4: people, terminal, construction, square, egg, ellipse, moon, sunny
		Entry(token: "person.2.fill", arcName: "people", title: "People", keywords: "people team group social"),
		Entry(token: "arc.terminal", arcName: "terminal", title: "Terminal", keywords: "terminal code shell cli dev"),
		Entry(token: "wrench.and.screwdriver.fill", arcName: "construction", title: "Tools", keywords: "tools construction settings build fix dev"),
		Entry(token: "square.fill", arcName: "square", title: "Square", keywords: "square block shape"),
		Entry(token: "oval.portrait.fill", arcName: "egg", title: "Egg", keywords: "egg oval shape"),
		Entry(token: "circle.fill", arcName: "ellipse", title: "Circle", keywords: "circle ellipse dot shape"),
		Entry(token: "moon.fill", arcName: "moon", title: "Moon", keywords: "moon night dark sleep"),
		Entry(token: "sun.max.fill", arcName: "sunny", title: "Sun", keywords: "sun sunny day light bright"),

		// Row 5: planet, leaf, cloud, paw, bag, gift, bed, restaurant
		Entry(token: "arc.planet", arcName: "planet", title: "Planet", keywords: "planet saturn space explore universe"),
		Entry(token: "leaf.fill", arcName: "leaf", title: "Leaf", keywords: "leaf nature eco plant"),
		Entry(token: "cloud.fill", arcName: "cloud", title: "Cloud", keywords: "cloud sync weather sky"),
		Entry(token: "pawprint.fill", arcName: "paw", title: "Paw", keywords: "paw pet animal dog cat"),
		Entry(token: "basket.fill", arcName: "bag", title: "Basket", keywords: "basket bag shop store shopping"),
		Entry(token: "gift.fill", arcName: "gift", title: "Gift", keywords: "gift present reward"),
		Entry(token: "bed.double.fill", arcName: "bed", title: "Bed", keywords: "bed sleep home rest"),
		Entry(token: "fork.knife", arcName: "restaurant", title: "Food", keywords: "food restaurant dining eat"),

		// Row 6: barbell, airplane, musicalNote, colorPallete, video, bandage, code, baseball
		Entry(token: "dumbbell.fill", arcName: "barbell", title: "Fitness", keywords: "barbell gym fitness workout health"),
		Entry(token: "airplane", arcName: "airplane", title: "Airplane", keywords: "airplane travel flight trip"),
		Entry(token: "arc.music", arcName: "musicalNote", title: "Music", keywords: "music song audio melody notes fun"),
		Entry(token: "paintpalette.fill", arcName: "colorPallete", title: "Palette", keywords: "art design paint palette color creative"),
		Entry(token: "video.fill", arcName: "video", title: "Video", keywords: "video camera movie call"),
		Entry(token: "bandage.fill", arcName: "bandage", title: "Bandage", keywords: "health medical bandage"),
		Entry(token: "arc.code", arcName: "code", title: "Code", keywords: "code html programming brackets dev"),
		Entry(token: "baseball.fill", arcName: "baseball", title: "Baseball", keywords: "baseball sports ball"),

		// Row 7: cloudOutline, map, bonfire, pizza, skull, receipt, thumbsUp, train
		Entry(token: "cloud", arcName: "cloudOutline", title: "Cloud Outline", keywords: "cloud outline sky"),
		Entry(token: "map.fill", arcName: "map", title: "Map", keywords: "map location travel guide"),
		Entry(token: "arc.campfire", arcName: "bonfire", title: "Campfire", keywords: "campfire bonfire fire outdoor camp flame"),
		Entry(token: "arc.pizza", arcName: "pizza", title: "Pizza", keywords: "pizza food slice lunch"),
		Entry(token: "arc.skull", arcName: "skull", title: "Skull", keywords: "skull pirate spooky game"),
		Entry(token: "scroll.fill", arcName: "receipt", title: "Receipt", keywords: "receipt scroll notes document"),
		Entry(token: "hand.thumbsup.fill", arcName: "thumbsUp", title: "Thumbs Up", keywords: "thumbs up like approve"),
		Entry(token: "tram.fill", arcName: "train", title: "Train", keywords: "train tram transit subway commute"),
	]

	private static let entryByToken: [String: Entry] = {
		Dictionary(uniqueKeysWithValues: all.map { ($0.token, $0) })
	}()

	static func entry(for icon: WorkspaceIcon) -> Entry? {
		entryByToken[icon.canonicalToken]
	}

	static func entry(for rawToken: String) -> Entry? {
		entry(for: WorkspaceIconCodec.decode(rawToken))
	}

	/// Maps legacy wireframe SF Symbol names and raw Arc `SidebarIconType` names to their
	/// canonical 8x7 picker token so saved Spaces highlight accurately in the grid.
	static func canonicalToken(for rawToken: String) -> String {
		WorkspaceIconCodec.canonicalToken(for: rawToken)
	}
}

/// Unified high-craft monochrome vector renderer for Original Arc Space icons.
///
/// Icons whose stock macOS SF Symbols are wireframe, overly thin, or silhouette-mismatched
/// against Original Arc's solid Ionicons set (`asterisk`, `circle.grid.3x3.fill`,
/// `square.stack.fill`, `tray.fill`, `calendar`, `oval.portrait.fill`, `fork.knife`,
/// `dumbbell.fill`, `scroll.fill`) are drawn with dedicated single-transparency-layer
/// CoreGraphics vector paths so every glyph in the 8x7 grid shares cohesive solid weight.
enum ArcSpaceIconGlyphRenderer {
	enum DedicatedVectorGlyph: String, CaseIterable {
		case medical = "asterisk"
		case apps = "circle.grid.3x3.fill"
		case albums = "square.stack.fill"
		case fileTrayFull = "tray.fill"
		case calendar = "calendar"
		case egg = "oval.portrait.fill"
		case restaurant = "fork.knife"
		case barbell = "dumbbell.fill"
		case receipt = "scroll.fill"
	}

	static func hasDedicatedVectorGlyph(for icon: WorkspaceIcon) -> Bool {
		switch icon.canonical {
		case .custom:
			return true
		case .symbol(let name):
			return DedicatedVectorGlyph(rawValue: name) != nil
		case .none, .emoji, .raw:
			return false
		}
	}

	static func hasDedicatedVectorGlyph(for iconName: String) -> Bool {
		hasDedicatedVectorGlyph(for: WorkspaceIconCodec.decode(iconName))
	}

	/// Draws any typed Space icon (custom Arc vector glyph, dedicated solid vector override,
	/// or optically centered solid SF Symbol) into a flipped (`top-left = (0,0)`) CGContext.
	static func draw(
		icon: WorkspaceIcon,
		in ctx: CGContext,
		rect: CGRect,
		fillColor: CGColor
	) {
		switch icon.canonical {
		case .none, .emoji:
			return
		case .custom(let custom):
			custom.draw(in: ctx, rect: rect, fillColor: fillColor)
		case .symbol(let name):
			if let dedicated = DedicatedVectorGlyph(rawValue: name) {
				drawDedicated(dedicated, in: ctx, rect: rect, fillColor: fillColor)
			} else {
				drawSystemSymbol(name, in: ctx, rect: rect, fillColor: fillColor)
			}
		case .raw(let raw):
			drawSystemSymbol(raw, in: ctx, rect: rect, fillColor: fillColor)
		}
	}

	/// Draws any Space icon token (custom Arc vector glyph, dedicated solid vector override,
	/// or optically centered solid SF Symbol) into a flipped (`top-left = (0,0)`) CGContext.
	static func draw(
		iconName: String,
		in ctx: CGContext,
		rect: CGRect,
		fillColor: CGColor
	) {
		draw(icon: WorkspaceIconCodec.decode(iconName), in: ctx, rect: rect, fillColor: fillColor)
	}

	static func renderTemplateNSImage(for icon: WorkspaceIcon, pointSize: CGFloat = 15) -> NSImage? {
		switch icon.canonical {
		case .none, .emoji:
			return nil
		case .custom(let custom):
			return custom.renderTemplateNSImage(pointSize: pointSize)
		case .symbol(let name):
			if let dedicated = DedicatedVectorGlyph(rawValue: name) {
				let size = NSSize(width: pointSize, height: pointSize)
				let image = NSImage(size: size, flipped: true) { rect in
					guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
					drawDedicated(dedicated, in: ctx, rect: rect, fillColor: NSColor.black.cgColor)
					return true
				}
				image.isTemplate = true
				return image
			}
			guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
				return nil
			}
			let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
			let configured = symbol.withSymbolConfiguration(config) ?? symbol
			configured.isTemplate = true
			return configured
		case .raw(let raw):
			guard let symbol = NSImage(systemSymbolName: raw, accessibilityDescription: nil) else {
				return nil
			}
			let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
			let configured = symbol.withSymbolConfiguration(config) ?? symbol
			configured.isTemplate = true
			return configured
		}
	}

	static func renderTemplateNSImage(for iconName: String, pointSize: CGFloat = 15) -> NSImage? {
		renderTemplateNSImage(for: WorkspaceIconCodec.decode(iconName), pointSize: pointSize)
	}

	private static func drawDedicated(
		_ glyph: DedicatedVectorGlyph,
		in ctx: CGContext,
		rect: CGRect,
		fillColor: CGColor
	) {
		let s = min(rect.width, rect.height)
		let ox = rect.midX - s * 0.5
		let oy = rect.midY - s * 0.5
		let p = { (x: CGFloat, y: CGFloat) -> CGPoint in
			CGPoint(x: ox + x * s, y: oy + y * s)
		}

		ctx.saveGState()
		let layerAlpha = fillColor.alpha
		let opaqueFill = fillColor.copy(alpha: 1.0) ?? fillColor
		ctx.setAlpha(layerAlpha)
		ctx.beginTransparencyLayer(auxiliaryInfo: nil)
		ctx.setFillColor(opaqueFill)
		ctx.setStrokeColor(opaqueFill)
		ctx.setLineCap(.round)
		ctx.setLineJoin(.round)

		switch glyph {
		case .medical:
			// Bold 6-spoke solid rounded medical asterisk matching Ionicons `medical`.
			let armWidth = s * 0.195
			let armLength = s * 0.74
			let corner = armWidth * 0.45
			for step in 0..<3 {
				ctx.saveGState()
				ctx.translateBy(x: rect.midX, y: rect.midY)
				ctx.rotate(by: CGFloat(step) * (.pi / 3.0))
				let armRect = CGRect(
					x: -armWidth * 0.5,
					y: -armLength * 0.5,
					width: armWidth,
					height: armLength
				)
				let path = CGPath(roundedRect: armRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
				ctx.addPath(path)
				ctx.fillPath()
				ctx.restoreGState()
			}

		case .apps:
			// Crisp 3x3 grid of solid rounded dots matching Ionicons `apps`.
			let dotSize = s * 0.195
			let gap = s * 0.082
			let total = dotSize * 3 + gap * 2
			let startX = rect.midX - total * 0.5
			let startY = rect.midY - total * 0.5
			let corner = dotSize * 0.44
			for row in 0..<3 {
				for col in 0..<3 {
					let cell = CGRect(
						x: startX + CGFloat(col) * (dotSize + gap),
						y: startY + CGFloat(row) * (dotSize + gap),
						width: dotSize,
						height: dotSize
					)
					let path = CGPath(roundedRect: cell, cornerWidth: corner, cornerHeight: corner, transform: nil)
					ctx.addPath(path)
					ctx.fillPath()
				}
			}

		case .albums:
			// Solid horizontal album card with two sleek stacked top bars matching Ionicons `albums`.
			let barH = max(1.0, s * 0.068)
			let topBar = CGRect(x: ox + s * 0.25, y: oy + s * 0.15, width: s * 0.50, height: barH)
			let midBar = CGRect(x: ox + s * 0.18, y: oy + s * 0.255, width: s * 0.64, height: barH)
			let card = CGRect(x: ox + s * 0.12, y: oy + s * 0.365, width: s * 0.76, height: s * 0.485)
			ctx.addPath(CGPath(roundedRect: topBar, cornerWidth: barH * 0.5, cornerHeight: barH * 0.5, transform: nil))
			ctx.addPath(CGPath(roundedRect: midBar, cornerWidth: barH * 0.5, cornerHeight: barH * 0.5, transform: nil))
			ctx.addPath(CGPath(roundedRect: card, cornerWidth: s * 0.12, cornerHeight: s * 0.12, transform: nil))
			ctx.fillPath()

		case .fileTrayFull:
			drawSystemSymbol("tray.full.fill", in: ctx, rect: rect, fillColor: opaqueFill, scaleFactor: 0.90)

		case .calendar:
			drawSystemSymbol("calendar", in: ctx, rect: rect, fillColor: opaqueFill, scaleFactor: 0.88)

		case .egg:
			// Tapered solid egg silhouette matching Ionicons `egg`.
			let egg = CGMutablePath()
			egg.move(to: p(0.50, 0.12))
			egg.addCurve(to: p(0.79, 0.58), control1: p(0.67, 0.12), control2: p(0.79, 0.37))
			egg.addCurve(to: p(0.50, 0.88), control1: p(0.79, 0.78), control2: p(0.67, 0.88))
			egg.addCurve(to: p(0.21, 0.58), control1: p(0.33, 0.88), control2: p(0.21, 0.78))
			egg.addCurve(to: p(0.50, 0.12), control1: p(0.21, 0.37), control2: p(0.33, 0.12))
			egg.closeSubpath()
			ctx.addPath(egg)
			ctx.fillPath()

		case .restaurant:
			drawSystemSymbol("fork.knife", in: ctx, rect: rect, fillColor: opaqueFill, scaleFactor: 0.86)

		case .barbell:
			drawSystemSymbol("dumbbell.fill", in: ctx, rect: rect, fillColor: opaqueFill, scaleFactor: 0.92)

		case .receipt:
			drawSystemSymbol("receipt.fill", in: ctx, rect: rect, fillColor: opaqueFill, scaleFactor: 0.86)
		}

		ctx.endTransparencyLayer()
		ctx.restoreGState()
	}

	static func drawSystemSymbol(
		_ name: String,
		in ctx: CGContext,
		rect: CGRect,
		fillColor: CGColor,
		scaleFactor: CGFloat = 0.88
	) {
		guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
			return
		}
		let pointSize = min(rect.width, rect.height) * scaleFactor
		let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
		let configured = base.withSymbolConfiguration(config) ?? base
		configured.isTemplate = true

		// Fit symbol proportionally inside rect while preserving aspect ratio.
		let symSize = configured.size
		guard symSize.width > 0, symSize.height > 0 else { return }
		let maxDim = min(rect.width, rect.height) * scaleFactor
		let scale = min(maxDim / symSize.width, maxDim / symSize.height)
		let drawW = symSize.width * scale
		let drawH = symSize.height * scale
		let drawRect = CGRect(
			x: rect.midX - drawW * 0.5,
			y: rect.midY - drawH * 0.5,
			width: drawW,
			height: drawH
		)

		var proposed = CGRect(origin: .zero, size: symSize)
		guard let cgImage = configured.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
			return
		}

		ctx.saveGState()
		// Context is flipped (y increases downward); invert locally so cgImage mask draws upright.
		ctx.translateBy(x: drawRect.minX, y: drawRect.maxY)
		ctx.scaleBy(x: 1, y: -1)
		let maskRect = CGRect(origin: .zero, size: drawRect.size)
		ctx.clip(to: maskRect, mask: cgImage)
		ctx.setFillColor(fillColor)
		ctx.fill(maskRect)
		ctx.restoreGState()
	}
}
