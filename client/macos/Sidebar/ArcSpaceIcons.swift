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

	static func entry(for rawToken: String) -> Entry? {
		let canonical = canonicalToken(for: rawToken)
		return entryByToken[canonical]
	}

	/// Maps legacy wireframe SF Symbol names and raw Arc `SidebarIconType` names to their
	/// canonical 8x7 picker token so saved Spaces highlight accurately in the grid.
	static func canonicalToken(for rawToken: String) -> String {
		let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return "" }
		if let custom = ArcCustomSpaceIcon.resolved(from: trimmed) {
			return custom.rawValue
		}
		if entryByToken[trimmed] != nil {
			return trimmed
		}
		switch trimmed {
		case "star": return "star.fill"
		case "bookmark": return "bookmark.fill"
		case "heart": return "heart.fill"
		case "flag": return "flag.fill"
		case "bolt", "flash": return "bolt.fill"
		case "triangle": return "triangle.fill"
		case "medical": return "asterisk"
		case "bell", "notifications": return "bell.fill"
		case "lightbulb", "bulb": return "lightbulb.fill"
		case "grid": return "square.grid.2x2.fill"
		case "apps": return "circle.grid.3x3.fill"
		case "layers": return "square.stack.3d.up.fill"
		case "server": return "arc.database"
		case "albums": return "square.stack.fill"
		case "folder": return "folder.fill"
		case "tray", "fileTrayFull": return "tray.fill"
		case "envelope", "mail": return "envelope.fill"
		case "checkbox": return "checkmark.square.fill"
		case "doc", "document": return "doc.fill"
		case "book": return "book.fill"
		case "bubble.left", "chatBubbleEllipses": return "ellipsis.bubble.fill"
		case "people": return "person.2.fill"
		case "wrench", "construction": return "wrench.and.screwdriver.fill"
		case "square": return "square.fill"
		case "egg": return "oval.portrait.fill"
		case "circle", "ellipse": return "circle.fill"
		case "moon": return "moon.fill"
		case "sun.max", "sunny": return "sun.max.fill"
		case "leaf": return "leaf.fill"
		case "pawprint", "paw": return "pawprint.fill"
		case "basket", "bag": return "basket.fill"
		case "gift": return "gift.fill"
		case "bed": return "bed.double.fill"
		case "restaurant": return "fork.knife"
		case "barbell": return "dumbbell.fill"
		case "paintpalette", "colorPallete": return "paintpalette.fill"
		case "video": return "video.fill"
		case "bandage": return "bandage.fill"
		case "baseball": return "baseball.fill"
		case "cloudOutline": return "cloud"
		case "map": return "map.fill"
		case "bonfire": return "arc.campfire"
		case "receipt": return "scroll.fill"
		case "thumbsUp": return "hand.thumbsup.fill"
		case "train": return "tram.fill"
		default: return trimmed
		}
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

	static func hasDedicatedVectorGlyph(for iconName: String) -> Bool {
		let canonical = ArcSpaceIconCatalog.canonicalToken(for: iconName)
		if ArcCustomSpaceIcon.resolved(from: canonical) != nil {
			return true
		}
		return DedicatedVectorGlyph(rawValue: canonical) != nil
	}

	/// Draws any Space icon token (custom Arc vector glyph, dedicated solid vector override,
	/// or optically centered solid SF Symbol) into a flipped (`top-left = (0,0)`) CGContext.
	static func draw(
		iconName: String,
		in ctx: CGContext,
		rect: CGRect,
		fillColor: CGColor
	) {
		let canonical = ArcSpaceIconCatalog.canonicalToken(for: iconName)
		if let custom = ArcCustomSpaceIcon.resolved(from: canonical) {
			custom.draw(in: ctx, rect: rect, fillColor: fillColor)
			return
		}
		if let dedicated = DedicatedVectorGlyph(rawValue: canonical) {
			drawDedicated(dedicated, in: ctx, rect: rect, fillColor: fillColor)
			return
		}
		drawSystemSymbol(canonical, in: ctx, rect: rect, fillColor: fillColor)
	}

	static func renderTemplateNSImage(for iconName: String, pointSize: CGFloat = 15) -> NSImage? {
		let canonical = ArcSpaceIconCatalog.canonicalToken(for: iconName)
		if let custom = ArcCustomSpaceIcon.resolved(from: canonical) {
			return custom.renderTemplateNSImage(pointSize: pointSize)
		}
		if let dedicated = DedicatedVectorGlyph(rawValue: canonical) {
			let size = NSSize(width: pointSize, height: pointSize)
			let image = NSImage(size: size, flipped: true) { rect in
				guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
				drawDedicated(dedicated, in: ctx, rect: rect, fillColor: NSColor.black.cgColor)
				return true
			}
			image.isTemplate = true
			return image
		}
		guard let symbol = NSImage(systemSymbolName: canonical, accessibilityDescription: nil) else {
			return nil
		}
		let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
		let configured = symbol.withSymbolConfiguration(config) ?? symbol
		configured.isTemplate = true
		return configured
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
			let armWidth = s * 0.205
			let armLength = s * 0.78
			let corner = armWidth * 0.34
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
			// Crisp 3x3 grid of solid rounded squares matching Ionicons `apps`.
			let dotSize = s * 0.215
			let gap = s * 0.085
			let total = dotSize * 3 + gap * 2
			let startX = rect.midX - total * 0.5
			let startY = rect.midY - total * 0.5
			let corner = dotSize * 0.36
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
			// Solid horizontal album card with two slim stacked top bars matching Ionicons `albums`.
			let barH = max(1.1, s * 0.072)
			let topBar = CGRect(x: ox + s * 0.24, y: oy + s * 0.13, width: s * 0.52, height: barH)
			let midBar = CGRect(x: ox + s * 0.16, y: oy + s * 0.245, width: s * 0.68, height: barH)
			let card = CGRect(x: ox + s * 0.09, y: oy + s * 0.365, width: s * 0.82, height: s * 0.505)
			ctx.addPath(CGPath(roundedRect: topBar, cornerWidth: barH * 0.5, cornerHeight: barH * 0.5, transform: nil))
			ctx.addPath(CGPath(roundedRect: midBar, cornerWidth: barH * 0.5, cornerHeight: barH * 0.5, transform: nil))
			ctx.addPath(CGPath(roundedRect: card, cornerWidth: s * 0.125, cornerHeight: s * 0.125, transform: nil))
			ctx.fillPath()

		case .fileTrayFull:
			// Solid trapezoidal inbox tray with two stacked document lines matching Ionicons `file-tray-full`.
			let body = CGMutablePath()
			body.move(to: p(0.22, 0.16))
			body.addLine(to: p(0.78, 0.16))
			body.addQuadCurve(to: p(0.85, 0.23), control: p(0.83, 0.16))
			body.addLine(to: p(0.92, 0.53))
			body.addLine(to: p(0.92, 0.77))
			body.addQuadCurve(to: p(0.81, 0.87), control: p(0.92, 0.87))
			body.addLine(to: p(0.19, 0.87))
			body.addQuadCurve(to: p(0.08, 0.77), control: p(0.08, 0.87))
			body.addLine(to: p(0.08, 0.53))
			body.addLine(to: p(0.15, 0.23))
			body.addQuadCurve(to: p(0.22, 0.16), control: p(0.17, 0.16))
			body.closeSubpath()
			ctx.addPath(body)
			ctx.fillPath()

			// Cut out upper tray interior with center front dip, then draw two crisp paper lines inside.
			ctx.setBlendMode(.clear)
			let cavity = CGMutablePath()
			cavity.move(to: p(0.25, 0.24))
			cavity.addLine(to: p(0.75, 0.24))
			cavity.addLine(to: p(0.82, 0.53))
			cavity.addLine(to: p(0.65, 0.53))
			cavity.addCurve(to: p(0.35, 0.53), control1: p(0.63, 0.65), control2: p(0.37, 0.65))
			cavity.addLine(to: p(0.18, 0.53))
			cavity.closeSubpath()
			ctx.addPath(cavity)
			ctx.fillPath()

			ctx.setBlendMode(.normal)
			let lineH = max(1.0, s * 0.068)
			let line1 = CGRect(x: ox + s * 0.30, y: oy + s * 0.305, width: s * 0.40, height: lineH)
			let line2 = CGRect(x: ox + s * 0.25, y: oy + s * 0.42, width: s * 0.50, height: lineH)
			ctx.addPath(CGPath(roundedRect: line1, cornerWidth: lineH * 0.5, cornerHeight: lineH * 0.5, transform: nil))
			ctx.addPath(CGPath(roundedRect: line2, cornerWidth: lineH * 0.5, cornerHeight: lineH * 0.5, transform: nil))
			ctx.fillPath()

		case .calendar:
			// Solid filled rounded calendar with binding rings and clean day-dot cutouts matching Ionicons `calendar`.
			let card = CGRect(x: ox + s * 0.11, y: oy + s * 0.18, width: s * 0.78, height: s * 0.72)
			ctx.addPath(CGPath(roundedRect: card, cornerWidth: s * 0.145, cornerHeight: s * 0.145, transform: nil))
			let pegW = max(1.2, s * 0.095)
			let pegH = s * 0.15
			let leftPeg = CGRect(x: ox + s * 0.27, y: oy + s * 0.095, width: pegW, height: pegH)
			let rightPeg = CGRect(x: ox + s * 0.73 - pegW, y: oy + s * 0.095, width: pegW, height: pegH)
			ctx.addPath(CGPath(roundedRect: leftPeg, cornerWidth: pegW * 0.5, cornerHeight: pegW * 0.5, transform: nil))
			ctx.addPath(CGPath(roundedRect: rightPeg, cornerWidth: pegW * 0.5, cornerHeight: pegW * 0.5, transform: nil))
			ctx.fillPath()

			// Cut out horizontal header divider slit and 2x3 day dots.
			ctx.setBlendMode(.clear)
			let slit = CGRect(x: ox + s * 0.11, y: oy + s * 0.37, width: s * 0.78, height: max(1.0, s * 0.068))
			ctx.fill(slit)
			let dot = s * 0.095
			for row in 0..<2 {
				for col in 0..<3 {
					let dx = ox + s * (0.245 + CGFloat(col) * 0.208)
					let dy = oy + s * (0.525 + CGFloat(row) * 0.175)
					ctx.fillEllipse(in: CGRect(x: dx, y: dy, width: dot, height: dot))
				}
			}
			ctx.setBlendMode(.normal)

		case .egg:
			// Tapered solid egg silhouette (narrower rounded top, fuller rounded bottom) matching Ionicons `egg`.
			let egg = CGMutablePath()
			egg.move(to: p(0.50, 0.09))
			egg.addCurve(to: p(0.81, 0.59), control1: p(0.68, 0.09), control2: p(0.81, 0.36))
			egg.addCurve(to: p(0.50, 0.91), control1: p(0.81, 0.80), control2: p(0.68, 0.91))
			egg.addCurve(to: p(0.19, 0.59), control1: p(0.32, 0.91), control2: p(0.19, 0.80))
			egg.addCurve(to: p(0.50, 0.09), control1: p(0.19, 0.36), control2: p(0.32, 0.09))
			egg.closeSubpath()
			ctx.addPath(egg)
			ctx.fillPath()

		case .restaurant:
			// Bold crossed fork & knife matching Ionicons `restaurant`.
			// Fork: diagonal from upper-left to lower-right.
			ctx.saveGState()
			ctx.translateBy(x: rect.midX, y: rect.midY)
			ctx.rotate(by: -0.785)
			let shaftW = max(1.2, s * 0.105)
			let forkShaft = CGRect(x: -shaftW * 0.5, y: -s * 0.14, width: shaftW, height: s * 0.60)
			ctx.addPath(CGPath(roundedRect: forkShaft, cornerWidth: shaftW * 0.5, cornerHeight: shaftW * 0.5, transform: nil))
			let headW = s * 0.28
			let headRect = CGRect(x: -headW * 0.5, y: -s * 0.46, width: headW, height: s * 0.34)
			ctx.addPath(CGPath(roundedRect: headRect, cornerWidth: s * 0.08, cornerHeight: s * 0.08, transform: nil))
			ctx.fillPath()
			// Fork tine cutouts
			ctx.setBlendMode(.clear)
			let tineW = max(0.8, s * 0.045)
			ctx.fill(CGRect(x: -headW * 0.22, y: -s * 0.48, width: tineW, height: s * 0.20))
			ctx.fill(CGRect(x: headW * 0.22 - tineW, y: -s * 0.48, width: tineW, height: s * 0.20))
			ctx.setBlendMode(.normal)
			ctx.restoreGState()

			// Knife: diagonal from upper-right to lower-left.
			ctx.saveGState()
			ctx.translateBy(x: rect.midX, y: rect.midY)
			ctx.rotate(by: 0.785)
			let knifeHandle = CGRect(x: -shaftW * 0.5, y: -s * 0.04, width: shaftW, height: s * 0.50)
			ctx.addPath(CGPath(roundedRect: knifeHandle, cornerWidth: shaftW * 0.5, cornerHeight: shaftW * 0.5, transform: nil))
			let blade = CGMutablePath()
			blade.move(to: CGPoint(x: -shaftW * 0.5, y: s * 0.02))
			blade.addLine(to: CGPoint(x: -shaftW * 0.5, y: -s * 0.46))
			blade.addCurve(
				to: CGPoint(x: shaftW * 1.15, y: -s * 0.16),
				control1: CGPoint(x: shaftW * 1.25, y: -s * 0.44),
				control2: CGPoint(x: shaftW * 1.30, y: -s * 0.26)
			)
			blade.addLine(to: CGPoint(x: shaftW * 0.5, y: s * 0.02))
			blade.closeSubpath()
			ctx.addPath(blade)
			ctx.fillPath()
			ctx.restoreGState()

		case .barbell:
			// Clean horizontal solid barbell matching Ionicons `barbell`.
			let barH = max(1.4, s * 0.125)
			let bar = CGRect(x: ox + s * 0.06, y: rect.midY - barH * 0.5, width: s * 0.88, height: barH)
			ctx.addPath(CGPath(roundedRect: bar, cornerWidth: barH * 0.5, cornerHeight: barH * 0.5, transform: nil))

			let innerW = s * 0.145
			let innerH = s * 0.48
			let outerW = s * 0.115
			let outerH = s * 0.34
			let r = s * 0.052
			ctx.addPath(CGPath(roundedRect: CGRect(x: ox + s * 0.23, y: rect.midY - innerH * 0.5, width: innerW, height: innerH), cornerWidth: r, cornerHeight: r, transform: nil))
			ctx.addPath(CGPath(roundedRect: CGRect(x: ox + s * 0.77 - innerW, y: rect.midY - innerH * 0.5, width: innerW, height: innerH), cornerWidth: r, cornerHeight: r, transform: nil))
			ctx.addPath(CGPath(roundedRect: CGRect(x: ox + s * 0.095, y: rect.midY - outerH * 0.5, width: outerW, height: outerH), cornerWidth: r * 0.85, cornerHeight: r * 0.85, transform: nil))
			ctx.addPath(CGPath(roundedRect: CGRect(x: ox + s * 0.905 - outerW, y: rect.midY - outerH * 0.5, width: outerW, height: outerH), cornerWidth: r * 0.85, cornerHeight: r * 0.85, transform: nil))
			ctx.fillPath()

		case .receipt:
			// Curled-bottom solid receipt with crisp line cutouts matching Ionicons `receipt`.
			let sheet = CGMutablePath()
			sheet.move(to: p(0.32, 0.12))
			sheet.addLine(to: p(0.84, 0.12))
			sheet.addQuadCurve(to: p(0.87, 0.16), control: p(0.87, 0.12))
			sheet.addLine(to: p(0.87, 0.77))
			sheet.addQuadCurve(to: p(0.76, 0.88), control: p(0.87, 0.88))
			sheet.addLine(to: p(0.19, 0.88))
			sheet.addQuadCurve(to: p(0.11, 0.80), control: p(0.11, 0.88))
			sheet.addLine(to: p(0.11, 0.69))
			sheet.addQuadCurve(to: p(0.16, 0.64), control: p(0.11, 0.64))
			sheet.addLine(to: p(0.31, 0.64))
			sheet.addLine(to: p(0.31, 0.15))
			sheet.addQuadCurve(to: p(0.32, 0.12), control: p(0.31, 0.12))
			sheet.closeSubpath()
			ctx.addPath(sheet)
			ctx.fillPath()

			ctx.setBlendMode(.clear)
			let lh = max(1.0, s * 0.068)
			let r1 = CGRect(x: ox + s * 0.42, y: oy + s * 0.27, width: s * 0.33, height: lh)
			let r2 = CGRect(x: ox + s * 0.42, y: oy + s * 0.42, width: s * 0.33, height: lh)
			let r3 = CGRect(x: ox + s * 0.42, y: oy + s * 0.57, width: s * 0.22, height: lh)
			let curl = CGRect(x: ox + s * 0.31, y: oy + s * 0.64, width: max(1.0, s * 0.065), height: s * 0.14)
			ctx.addPath(CGPath(roundedRect: r1, cornerWidth: lh * 0.5, cornerHeight: lh * 0.5, transform: nil))
			ctx.addPath(CGPath(roundedRect: r2, cornerWidth: lh * 0.5, cornerHeight: lh * 0.5, transform: nil))
			ctx.addPath(CGPath(roundedRect: r3, cornerWidth: lh * 0.5, cornerHeight: lh * 0.5, transform: nil))
			ctx.fillPath()
			ctx.fill(curl)
			ctx.setBlendMode(.normal)
		}

		ctx.endTransparencyLayer()
		ctx.restoreGState()
	}

	private static func drawSystemSymbol(
		_ name: String,
		in ctx: CGContext,
		rect: CGRect,
		fillColor: CGColor
	) {
		guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
			return
		}
		let pointSize = min(rect.width, rect.height) * 0.88
		let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
		let configured = base.withSymbolConfiguration(config) ?? base
		configured.isTemplate = true

		// Fit symbol proportionally inside rect while preserving aspect ratio.
		let symSize = configured.size
		guard symSize.width > 0, symSize.height > 0 else { return }
		let maxDim = min(rect.width, rect.height)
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
