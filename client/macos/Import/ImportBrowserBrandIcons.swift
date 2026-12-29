import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Monochrome Browser Brand Vector Icons

enum ImportBrowserBrandGlyphKind: Equatable, Hashable, CaseIterable {
	case arc
	case chrome
	case safari
	case firefox
	case brave
	case edge
	case vivaldi
	case htmlBookmarks
	case customFolder

	init(browserKind: ImportBrowserKind) {
		switch browserKind {
		case .arc:
			self = .arc
		case .chrome, .chromeBeta, .chromeCanary, .chromium:
			self = .chrome
		case .safari, .safariExport:
			self = .safari
		case .firefox:
			self = .firefox
		case .brave:
			self = .brave
		case .edge:
			self = .edge
		case .vivaldi:
			self = .vivaldi
		case .htmlBookmarks:
			self = .htmlBookmarks
		case .custom:
			self = .customFolder
		}
	}
}

struct ImportBrowserBrandShape: Shape {
	let glyph: ImportBrowserBrandGlyphKind
	let browserKind: ImportBrowserKind?

	init(kind: ImportBrowserKind) {
		self.glyph = ImportBrowserBrandGlyphKind(browserKind: kind)
		self.browserKind = kind
	}

	init(glyph: ImportBrowserBrandGlyphKind) {
		self.glyph = glyph
		self.browserKind = nil
	}

	func path(in rect: CGRect) -> Path {
		let side = min(rect.width, rect.height)
		guard side > 0 else { return Path() }
		let scale = side / 24.0
		let originX = rect.midX - side * 0.5
		let originY = rect.midY - side * 0.5

		let basePath = ImportBrowserBrandPathCache.path(for: glyph, browserKind: browserKind)
		var transform = CGAffineTransform(translationX: originX, y: originY)
			.scaledBy(x: scale, y: scale)
		if let transformed = basePath.copy(using: &transform) {
			return Path(transformed)
		}
		return Path(basePath)
	}
}

struct ImportBrowserBrandIconView: View {
	let kind: ImportBrowserKind
	var glyphSize: CGFloat = 20
	var boxSize: CGFloat = 24
	let foregroundColor: Color

	var body: some View {
		ImportBrowserBrandShape(kind: kind)
			.fill(foregroundColor, style: FillStyle(eoFill: false, antialiased: true))
			.frame(width: glyphSize, height: glyphSize)
			.frame(width: boxSize, height: boxSize)
			.accessibilityHidden(true)
	}
}

// MARK: - Verified Vector Path Cache

private enum ImportBrowserBrandVectorAsset: Hashable {
	case arc
	case chrome
	case chromium
	case safari
	case firefox
	case brave
	case edge
	case vivaldi
	case htmlBookmarks
	case customFolder

	init(glyph: ImportBrowserBrandGlyphKind, browserKind: ImportBrowserKind?) {
		if browserKind == .chromium {
			self = .chromium
			return
		}
		switch glyph {
		case .arc: self = .arc
		case .chrome: self = .chrome
		case .safari: self = .safari
		case .firefox: self = .firefox
		case .brave: self = .brave
		case .edge: self = .edge
		case .vivaldi: self = .vivaldi
		case .htmlBookmarks: self = .htmlBookmarks
		case .customFolder: self = .customFolder
		}
	}
}

private enum ImportBrowserBrandPathCache {
	private static let cachedPaths: [ImportBrowserBrandVectorAsset: CGPath] = [
		// Official Arc monochrome template vector from Arc.app ARCClients_BaseAssets.bundle (ArcTemplateIcon.pdf),
		// centered in a 24x24 viewBox preserving its native 22:18 aspect ratio.
		.arc: makeNormalizedPath(svgPath: arcSVG, viewBoxSize: 24.0),

		// Official Simple Icons (CC0 1.0) googlechrome.svg (24x24).
		.chrome: makeNormalizedPath(svgPath: chromeSVG, viewBoxSize: 24.0),

		// Official Remix Icon (Apache 2.0) ri/chrome-line.svg (24x24, 2..22 inset scaled to 0..24)
		// so Chromium matches Google Chrome's optical diameter while remaining visually distinct.
		.chromium: makeNormalizedPath(svgPath: chromiumSVG, viewBoxSize: 24.0, opticalScale: 24.0 / 20.0),

		// Official Font Awesome 6 Brands (CC BY 4.0) safari.svg (512x512).
		.safari: makeNormalizedPath(svgPath: safariSVG, viewBoxSize: 512.0),

		// Official Simple Icons (CC0 1.0) firefoxbrowser.svg (24x24).
		.firefox: makeNormalizedPath(svgPath: firefoxSVG, viewBoxSize: 24.0),

		// Official Simple Icons (CC0 1.0) brave.svg (24x24).
		.brave: makeNormalizedPath(svgPath: braveSVG, viewBoxSize: 24.0),

		// Official Simple Icons (CC0 1.0) microsoftedge.svg (24x24).
		.edge: makeNormalizedPath(svgPath: edgeSVG, viewBoxSize: 24.0),

		// Official Simple Icons (CC0 1.0) vivaldi.svg (24x24).
		.vivaldi: makeNormalizedPath(svgPath: vivaldiSVG, viewBoxSize: 24.0),

		// Official Material Design Icons (Apache 2.0) mdi/bookmark.svg (24x24).
		.htmlBookmarks: makeNormalizedPath(svgPath: bookmarkSVG, viewBoxSize: 24.0),

		// Official Material Design Icons (Apache 2.0) mdi/folder.svg (24x24).
		.customFolder: makeNormalizedPath(svgPath: folderSVG, viewBoxSize: 24.0),
	]

	static func path(for glyph: ImportBrowserBrandGlyphKind, browserKind: ImportBrowserKind?) -> CGPath {
		let asset = ImportBrowserBrandVectorAsset(glyph: glyph, browserKind: browserKind)
		return cachedPaths[asset] ?? CGMutablePath()
	}

	private static func makeNormalizedPath(
		svgPath: String,
		viewBoxSize: CGFloat,
		opticalScale: CGFloat = 1.0
	) -> CGPath {
		let raw = ImportSVGPathParser.parse(svgPath)
		let scale = (24.0 / viewBoxSize) * opticalScale
		let offset = 12.0 * (1.0 - opticalScale)
		if abs(scale - 1.0) < 0.0001 && abs(offset) < 0.0001 {
			return raw
		}
		var transform = CGAffineTransform(translationX: offset, y: offset)
			.scaledBy(x: scale, y: scale)
		return raw.copy(using: &transform) ?? raw
	}

	private static let arcSVG =
		"M5.496 21.006C5.685 20.837 5.839 20.632 5.948 20.402L6.728 18.763C6.743 18.73 6.751 18.694 6.752 18.657C6.752 "
		+ "18.62 6.746 18.584 6.732 18.55C6.719 18.516 6.698 18.485 6.673 18.459C6.647 18.433 6.616 18.413 6.582 18.399C5"
		+ ".786 18.075 5.021 17.678 4.298 17.213C4.116 17.096 3.934 16.974 3.752 16.849C3.719 16.827 3.683 16.812 3.644 1"
		+ "6.805C3.605 16.798 3.566 16.8 3.528 16.81C3.49 16.82 3.454 16.837 3.424 16.862C3.393 16.887 3.369 16.918 3.351"
		+ " 16.953L2.522 18.696C2.297 19.154 2.26 19.682 2.418 20.167C2.576 20.653 2.917 21.057 3.369 21.295C3.597 21.407"
		+ " 3.845 21.474 4.098 21.49C4.351 21.506 4.606 21.471 4.845 21.388C5.085 21.305 5.307 21.175 5.496 21.006ZM0.661"
		+ " 11.463C2.202 15.273 6.857 18.259 11.261 18.259C12.231 18.256 13.197 18.128 14.134 17.876C14.173 17.867 14.21 "
		+ "17.849 14.241 17.823C14.273 17.798 14.298 17.766 14.316 17.729C14.333 17.693 14.342 17.653 14.342 17.612C14.34"
		+ "2 17.572 14.333 17.532 14.316 17.495L12.87 14.459C12.844 14.404 12.801 14.36 12.746 14.333C12.692 14.305 12.63"
		+ " 14.297 12.571 14.31C12.139 14.389 11.701 14.43 11.261 14.432C8.398 14.432 5.174 12.415 4.209 10.028C4.119 9.7"
		+ "88 3.982 9.57 3.807 9.384C3.631 9.199 3.42 9.05 3.186 8.948C2.952 8.845 2.7 8.79 2.445 8.787C2.189 8.783 1.936"
		+ " 8.83 1.699 8.926C1.462 9.022 1.247 9.164 1.066 9.344C0.885 9.525 0.742 9.739 0.645 9.976C0.548 10.212 0.5 10."
		+ "465 0.503 10.721C0.505 10.976 0.559 11.228 0.661 11.463ZM18.755 21.495C19.008 21.479 19.256 21.412 19.483 21.2"
		+ "99L19.483 21.295C19.935 21.057 20.276 20.652 20.433 20.167C20.591 19.681 20.553 19.153 20.327 18.696L13.163 3."
		+ "603C13.04 3.35 12.864 3.126 12.646 2.947C12.428 2.768 12.174 2.639 11.901 2.569C11.628 2.499 11.343 2.489 11.0"
		+ "66 2.539C10.789 2.59 10.526 2.701 10.296 2.864C10.058 3.026 9.869 3.25 9.75 3.512L6.253 10.867C6.228 10.918 6."
		+ "22 10.974 6.229 11.029C6.238 11.084 6.264 11.135 6.304 11.175C7.13 11.983 8.125 12.598 9.218 12.975C9.281 12.9"
		+ "96 9.349 12.993 9.411 12.967C9.472 12.94 9.521 12.893 9.549 12.833L11.167 9.43C11.19 9.381 11.227 9.339 11.273"
		+ " 9.31C11.319 9.28 11.373 9.265 11.427 9.265C11.482 9.265 11.535 9.28 11.581 9.31C11.628 9.339 11.664 9.381 11."
		+ "688 9.43L16.906 20.406C17.015 20.636 17.168 20.841 17.357 21.011C17.546 21.181 17.767 21.311 18.007 21.394C18."
		+ "247 21.477 18.501 21.511 18.755 21.495ZM17.951 11.055C17.945 11.105 17.954 11.156 17.975 11.202L19.52 14.414C1"
		+ "9.539 14.453 19.568 14.487 19.603 14.513C19.638 14.54 19.679 14.557 19.722 14.564C19.766 14.571 19.81 14.568 1"
		+ "9.852 14.554C19.894 14.541 19.932 14.518 19.962 14.486C21.7 12.764 22.902 10.575 23.423 8.184C23.494 7.901 23."
		+ "5 7.605 23.44 7.32C23.379 7.034 23.255 6.766 23.075 6.536C22.896 6.306 22.666 6.119 22.404 5.991C22.142 5.863 "
		+ "21.854 5.796 21.562 5.796C21.119 5.797 20.691 5.95 20.349 6.231C20.008 6.511 19.774 6.902 19.687 7.335C19.412 "
		+ "8.643 18.837 9.869 18.008 10.916C17.977 10.956 17.957 11.004 17.951 11.055Z"

	private static let chromeSVG =
		"M12 0C8.21 0 4.831 1.757 2.632 4.501l3.953 6.848A5.454 5.454 0 0 1 12 6.545h10.691A12 12 0 0 0 12 0zM1.931 5.4"
		+ "7A11.943 11.943 0 0 0 0 12c0 6.012 4.42 10.991 10.189 11.864l3.953-6.847a5.45 5.45 0 0 1-6.865-2.29zm13.342 2."
		+ "166a5.446 5.446 0 0 1 1.45 7.09l.002.001h-.002l-5.344 9.257c.206.01.413.016.621.016 6.627 0 12-5.373 12-12 0-1"
		+ ".54-.29-3.011-.818-4.364zM12 16.364a4.364 4.364 0 1 1 0-8.728 4.364 4.364 0 0 1 0 8.728Z"

	private static let chromiumSVG =
		"m10.365 19.833l1.93-3.342q-.147.009-.295.009a4.5 4.5 0 0 1-3.94-2.325L4.795 8.52a8.003 8.003 0 0 0 5.57 11.313"
		+ "m2.225.146A8 8 0 0 0 19.602 9.5h-3.86c.479.715.758 1.575.758 2.5c0 .848-.234 1.64-.642 2.318zm1.553-6.691l.022"
		+ "-.038a2.5 2.5 0 1 0-4.354-.042l.024.042a2.5 2.5 0 0 0 4.308.037m-8.108-6.62l1.928 3.34A4.5 4.5 0 0 1 12 7.5h6."
		+ "615A7.99 7.99 0 0 0 12 4a7.98 7.98 0 0 0-5.965 2.669M12 22C6.477 22 2 17.523 2 12S6.477 2 12 2s10 4.477 10 10s"
		+ "-4.477 10-10 10"

	private static let safariSVG =
		"m274.69 274.69l-37.38-37.38L166 346ZM256 8C119 8 8 119 8 256s111 248 248 248s248-111 248-248S393 8 256 8m155.8"
		+ "5 174.79l14.78-6.13a8 8 0 0 1 10.45 4.34a8 8 0 0 1-4.33 10.46L418 197.57a8 8 0 0 1-10.45-4.33a8 8 0 0 1 4.3-10"
		+ ".45M314.43 94l6.12-14.78a8 8 0 0 1 10.45-4.3a8 8 0 0 1 4.33 10.45l-6.13 14.78a8 8 0 0 1-10.45 4.33A8 8 0 0 1 3"
		+ "14.43 94M256 60a8 8 0 0 1 8 8v16a8 8 0 0 1-8 8a8 8 0 0 1-8-8V68a8 8 0 0 1 8-8m-75 14.92a8 8 0 0 1 10.46 4.33L1"
		+ "97.57 94a8 8 0 1 1-14.78 6.12l-6.13-14.78A8 8 0 0 1 181 74.92m-63.58 42.49a8 8 0 0 1 11.31 0L140 128.72a8 8 0 "
		+ "0 1 0 11.28a8 8 0 0 1-11.31 0l-11.31-11.31a8 8 0 0 1 .03-11.28ZM60 256a8 8 0 0 1 8-8h16a8 8 0 0 1 8 8a8 8 0 0 "
		+ "1-8 8H68a8 8 0 0 1-8-8m40.15 73.21l-14.78 6.13A8 8 0 0 1 74.92 331a8 8 0 0 1 4.33-10.46L94 314.43a8 8 0 0 1 10"
		+ ".45 4.33a8 8 0 0 1-4.3 10.45m4.33-136A8 8 0 0 1 94 197.57l-14.78-6.12a8 8 0 0 1-4.3-10.45a8 8 0 0 1 10.45-4.33"
		+ "l14.78 6.13a8 8 0 0 1 4.33 10.44ZM197.57 418l-6.12 14.78a8 8 0 0 1-14.79-6.12l6.13-14.78a8 8 0 1 1 14.78 6.12M"
		+ "264 444a8 8 0 0 1-8 8a8 8 0 0 1-8-8v-16a8 8 0 0 1 8-8a8 8 0 0 1 8 8Zm67-6.92a8 8 0 0 1-10.46-4.33L314.43 418a8"
		+ " 8 0 0 1 4.33-10.45a8 8 0 0 1 10.45 4.33l6.13 14.78a8 8 0 0 1-4.34 10.42m63.58-42.49a8 8 0 0 1-11.31 0L372 383"
		+ ".28a8 8 0 0 1 0-11.28a8 8 0 0 1 11.31 0l11.31 11.31a8 8 0 0 1-.03 11.28ZM286.25 286.25L110.34 401.66l115.41-17"
		+ "5.91l175.91-115.41ZM437.08 331a8 8 0 0 1-10.45 4.33l-14.78-6.13a8 8 0 0 1-4.33-10.45a8 8 0 0 1 10.48-4.32l14.7"
		+ "8 6.12a8 8 0 0 1 4.3 10.45m6.92-67h-16a8 8 0 0 1-8-8a8 8 0 0 1 8-8h16a8 8 0 0 1 8 8a8 8 0 0 1-8 8"

	private static let firefoxSVG =
		"M8.824 7.287c.008 0 .004 0 0 0zm-2.8-1.4c.006 0 .003 0 0 0zm16.754 2.161c-.505-1.215-1.53-2.528-2.333-2.943.65"
		+ "4 1.283 1.033 2.57 1.177 3.53l.002.02c-1.314-3.278-3.544-4.6-5.366-7.477-.091-.147-.184-.292-.273-.446a3.545 3"
		+ ".545 0 01-.13-.24 2.118 2.118 0 01-.172-.46.03.03 0 00-.027-.03.038.038 0 00-.021 0l-.006.001a.037.037 0 00-.0"
		+ "1.005L15.624 0c-2.585 1.515-3.657 4.168-3.932 5.856a6.197 6.197 0 00-2.305.587.297.297 0 00-.147.37c.057.162.2"
		+ "4.24.396.17a5.622 5.622 0 012.008-.523l.067-.005a5.847 5.847 0 011.957.222l.095.03a5.816 5.816 0 01.616.228c.0"
		+ "8.036.16.073.238.112l.107.055a5.835 5.835 0 01.368.211 5.953 5.953 0 012.034 2.104c-.62-.437-1.733-.868-2.803-"
		+ ".681 4.183 2.09 3.06 9.292-2.737 9.02a5.164 5.164 0 01-1.513-.292 4.42 4.42 0 01-.538-.232c-1.42-.735-2.593-2."
		+ "121-2.74-3.806 0 0 .537-2 3.845-2 .357 0 1.38-.998 1.398-1.287-.005-.095-2.029-.9-2.817-1.677-.422-.416-.622-."
		+ "616-.8-.767a3.47 3.47 0 00-.301-.227 5.388 5.388 0 01-.032-2.842c-1.195.544-2.124 1.403-2.8 2.163h-.006c-.46-."
		+ "584-.428-2.51-.402-2.913-.006-.025-.343.176-.389.206-.406.29-.787.616-1.136.974-.397.403-.76.839-1.085 1.303a9"
		+ ".816 9.816 0 00-1.562 3.52c-.003.013-.11.487-.19 1.073-.013.09-.026.181-.037.272a7.8 7.8 0 00-.069.667l-.002.0"
		+ "34-.023.387-.001.06C.386 18.795 5.593 24 12.016 24c5.752 0 10.527-4.176 11.463-9.661.02-.149.035-.298.052-.448"
		+ ".232-1.994-.025-4.09-.753-5.844z"

	private static let braveSVG =
		"M15.68 0l2.096 2.38s1.84-.512 2.709.358c.868.87 1.584 1.638 1.584 1.638l-.562 1.381.715 2.047s-2.104 7.98-2.35"
		+ " 8.955c-.486 1.919-.818 2.66-2.198 3.633-1.38.972-3.884 2.66-4.293 2.916-.409.256-.92.692-1.38.692-.46 0-.97-."
		+ "436-1.38-.692a185.796 185.796 0 01-4.293-2.916c-1.38-.973-1.712-1.714-2.197-3.633-.247-.975-2.351-8.955-2.351-"
		+ "8.955l.715-2.047-.562-1.381s.716-.768 1.585-1.638c.868-.87 2.708-.358 2.708-.358L8.321 0h7.36zm-3.679 14.936c-"
		+ ".14 0-1.038.317-1.758.69-.72.373-1.242.637-1.409.742-.167.104-.065.301.087.409.152.107 2.194 1.69 2.393 1.866."
		+ "198.175.489.464.687.464.198 0 .49-.29.688-.464.198-.175 2.24-1.759 2.392-1.866.152-.108.254-.305.087-.41-.167-"
		+ ".104-.689-.368-1.41-.741-.72-.373-1.617-.69-1.757-.69zm0-11.278s-.409.001-1.022.206-1.278.46-1.584.46c-.307 0-"
		+ "2.581-.434-2.581-.434S4.119 7.152 4.119 7.849c0 .697.339.881.68 1.243l2.02 2.149c.192.203.59.511.356 1.066-.23"
		+ "5.555-.58 1.26-.196 1.977.384.716 1.042 1.194 1.464 1.115.421-.08 1.412-.598 1.776-.834.364-.237 1.518-1.19 1."
		+ "518-1.554 0-.365-1.193-1.02-1.413-1.168-.22-.15-1.226-.725-1.247-.95-.02-.227-.012-.293.284-.851.297-.559.831-"
		+ "1.304.742-1.8-.089-.495-.95-.753-1.565-.986-.615-.232-1.799-.671-1.947-.74-.148-.068-.11-.133.339-.175.448-.04"
		+ "3 1.719-.212 2.292-.052.573.16 1.552.403 1.632.532.079.13.149.134.067.579-.081.445-.5 2.581-.541 2.96-.04.38-."
		+ "12.63.288.724.409.094 1.097.256 1.333.256s.924-.162 1.333-.256c.408-.093.329-.344.288-.723-.04-.38-.46-2.516-."
		+ "541-2.961-.082-.445-.012-.45.067-.579.08-.129 1.059-.372 1.632-.532.573-.16 1.845.009 2.292.052.449.042.487.10"
		+ "7.339.175-.148.069-1.332.508-1.947.74-.615.233-1.476.49-1.565.986-.09.496.445 1.241.742 1.8.297.558.304.624.28"
		+ "4.85-.02.226-1.026.802-1.247.95-.22.15-1.413.804-1.413 1.169 0 .364 1.154 1.317 1.518 1.554.364.236 1.355.755 "
		+ "1.776.834.422.079 1.08-.4 1.464-1.115.384-.716.039-1.422-.195-1.977-.235-.555.163-.863.355-1.066l2.02-2.149c.3"
		+ "41-.362.68-.546.68-1.243 0-.697-2.695-3.96-2.695-3.96s-2.274.436-2.58.436c-.307 0-.972-.256-1.585-.461-.613-.2"
		+ "05-1.022-.206-1.022-.206z"

	private static let edgeSVG =
		"M21.86 17.86q.14 0 .25.12.1.13.1.25t-.11.33l-.32.46-.43.53-.44.5q-.21.25-.38.42l-.22.23q-.58.53-1.34 1.04-.76."
		+ "51-1.6.91-.86.4-1.74.64t-1.67.24q-.9 0-1.69-.28-.8-.28-1.48-.78-.68-.5-1.22-1.17-.53-.66-.92-1.44-.38-.77-.58-"
		+ "1.6-.2-.83-.2-1.67 0-1 .32-1.96.33-.97.87-1.8.14.95.55 1.77.41.82 1.02 1.5.6.68 1.38 1.21.78.54 1.64.9.86.36 1"
		+ ".77.56.92.2 1.8.2 1.12 0 2.18-.24 1.06-.23 2.06-.72l.2-.1.2-.05zm-15.5-1.27q0 1.1.27 2.15.27 1.06.78 2.03.51.9"
		+ "6 1.24 1.77.74.82 1.66 1.4-1.47-.2-2.8-.74-1.33-.55-2.48-1.37-1.15-.83-2.08-1.9-.92-1.07-1.58-2.33T.36 14.94Q0"
		+ " 13.54 0 12.06q0-.81.32-1.49.31-.68.83-1.23.53-.55 1.2-.96.66-.4 1.35-.66.74-.27 1.5-.39.78-.12 1.55-.12.7 0 1"
		+ ".42.1.72.12 1.4.35.68.23 1.32.57.63.35 1.16.83-.35 0-.7.07-.33.07-.65.23v-.02q-.63.28-1.2.74-.57.46-1.05 1.04-"
		+ ".48.58-.87 1.26-.38.67-.65 1.39-.27.71-.42 1.44-.15.72-.15 1.38zM11.96.06q1.7 0 3.33.39 1.63.38 3.07 1.15 1.43"
		+ ".77 2.62 1.93 1.18 1.16 1.98 2.7.49.94.76 1.96.28 1 .28 2.08 0 .89-.23 1.7-.24.8-.69 1.48-.45.68-1.1 1.22-.64."
		+ "53-1.45.88-.54.24-1.11.36-.58.13-1.16.13-.42 0-.97-.03-.54-.03-1.1-.12-.55-.1-1.05-.28-.5-.19-.84-.5-.12-.09-."
		+ "23-.24-.1-.16-.1-.33 0-.15.16-.35.16-.2.35-.5.2-.28.36-.68.16-.4.16-.95 0-1.06-.4-1.96-.4-.91-1.06-1.64-.66-.7"
		+ "4-1.52-1.28-.86-.55-1.79-.89-.84-.3-1.72-.44-.87-.14-1.76-.14-1.55 0-3.06.45T.94 7.55q.71-1.74 1.81-3.13 1.1-1"
		+ ".38 2.52-2.35Q6.68 1.1 8.37.58q1.7-.52 3.58-.52Z"

	private static let vivaldiSVG =
		"M12 0C6.75 0 3.817 0 1.912 1.904.007 3.81 0 6.75 0 12s0 8.175 1.912 10.08C3.825 23.985 6.75 24 12 24c5.25 0 8."
		+ "183 0 10.088-1.904C23.993 20.19 24 17.25 24 12s0-8.175-1.912-10.08C20.175.015 17.25 0 12 0zm-.168 3a9 9 0 016."
		+ "49 2.648 9 9 0 010 12.704A9 9 0 1111.832 3zM7.568 7.496a1.433 1.433 0 00-.142.004A1.5 1.5 0 006.21 9.75l1.701 "
		+ "3c.93 1.582 1.839 3.202 2.791 4.822a1.417 1.417 0 001.41.75 1.5 1.5 0 001.223-.81l4.447-7.762A1.56 1.56 0 0018"
		+ " 8.768a1.5 1.5 0 10-2.828.914 2.513 2.513 0 01.256 1.119v.246a2.393 2.393 0 01-2.52 2.13 2.348 2.348 0 01-1.96"
		+ "5-1.214c-.307-.51-.6-1.035-.9-1.553-.42-.72-.826-1.41-1.246-2.16a1.433 1.433 0 00-1.229-.754Z"

	private static let bookmarkSVG =
		"M17 3H7a2 2 0 0 0-2 2v16l7-3l7 3V5a2 2 0 0 0-2-2"

	private static let folderSVG =
		"M10 4H4c-1.11 0-2 .89-2 2v12a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-8z"
}

// MARK: - W3C SVG 1.1 Path Parser

private enum ImportSVGPathParser {
	static func parse(_ data: String) -> CGPath {
		let path = CGMutablePath()
		let bytes = Array(data.utf8)
		let count = bytes.count
		var index = 0

		func skipSeparators() {
			while index < count {
				let c = bytes[index]
				if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x2C {
					index += 1
				} else {
					break
				}
			}
		}

		func isCommand(_ c: UInt8) -> Bool {
			switch c {
			case UInt8(ascii: "M"), UInt8(ascii: "m"),
				 UInt8(ascii: "L"), UInt8(ascii: "l"),
				 UInt8(ascii: "H"), UInt8(ascii: "h"),
				 UInt8(ascii: "V"), UInt8(ascii: "v"),
				 UInt8(ascii: "C"), UInt8(ascii: "c"),
				 UInt8(ascii: "S"), UInt8(ascii: "s"),
				 UInt8(ascii: "Q"), UInt8(ascii: "q"),
				 UInt8(ascii: "T"), UInt8(ascii: "t"),
				 UInt8(ascii: "A"), UInt8(ascii: "a"),
				 UInt8(ascii: "Z"), UInt8(ascii: "z"):
				return true
			default:
				return false
			}
		}

		func readNumber() -> CGFloat? {
			skipSeparators()
			guard index < count else { return nil }
			let start = index
			if bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
				index += 1
			}
			var hasDigits = false
			while index < count && bytes[index] >= UInt8(ascii: "0") && bytes[index] <= UInt8(ascii: "9") {
				hasDigits = true
				index += 1
			}
			if index < count && bytes[index] == UInt8(ascii: ".") {
				index += 1
				while index < count && bytes[index] >= UInt8(ascii: "0") && bytes[index] <= UInt8(ascii: "9") {
					hasDigits = true
					index += 1
				}
			}
			if !hasDigits {
				index = start
				return nil
			}
			if index < count && (bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E")) {
				let expPos = index
				index += 1
				if index < count && (bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-")) {
					index += 1
				}
				var expDigits = false
				while index < count && bytes[index] >= UInt8(ascii: "0") && bytes[index] <= UInt8(ascii: "9") {
					expDigits = true
					index += 1
				}
				if !expDigits {
					index = expPos
				}
			}
			guard let text = String(bytes: bytes[start..<index], encoding: .ascii),
				  let value = Double(text) else {
				return nil
			}
			return CGFloat(value)
		}

		func readFlag() -> Bool? {
			skipSeparators()
			guard index < count else { return nil }
			if bytes[index] == UInt8(ascii: "0") {
				index += 1
				return false
			}
			if bytes[index] == UInt8(ascii: "1") {
				index += 1
				return true
			}
			return nil
		}

		// Converts an SVG elliptical arc segment to cubic Bezier curves per W3C SVG 1.1 F.6.5-F.6.6.
		func addEllipticalArc(
			from p1: CGPoint,
			rx inRx: CGFloat,
			ry inRy: CGFloat,
			xAxisRotationDeg: CGFloat,
			largeArc: Bool,
			sweep: Bool,
			to p2: CGPoint
		) {
			if p1 == p2 { return }
			var rx = abs(inRx)
			var ry = abs(inRy)
			if rx == 0 || ry == 0 {
				path.addLine(to: p2)
				return
			}

			let phi = xAxisRotationDeg * .pi / 180.0
			let cosPhi = cos(phi)
			let sinPhi = sin(phi)

			let dx2 = (p1.x - p2.x) * 0.5
			let dy2 = (p1.y - p2.y) * 0.5
			let x1p = cosPhi * dx2 + sinPhi * dy2
			let y1p = -sinPhi * dx2 + cosPhi * dy2

			let x1pSq = x1p * x1p
			let y1pSq = y1p * y1p
			var rxSq = rx * rx
			var rySq = ry * ry

			let lambda = x1pSq / rxSq + y1pSq / rySq
			if lambda > 1.0 {
				let scale = sqrt(lambda)
				rx *= scale
				ry *= scale
				rxSq = rx * rx
				rySq = ry * ry
			}

			let numerator = max(0.0, rxSq * rySq - rxSq * y1pSq - rySq * x1pSq)
			let denominator = rxSq * y1pSq + rySq * x1pSq
			let coefficient = (largeArc == sweep ? -1.0 : 1.0) * (denominator > 0 ? sqrt(numerator / denominator) : 0.0)
			let cxp = coefficient * (rx * y1p / ry)
			let cyp = coefficient * -(ry * x1p / rx)

			let cx = cosPhi * cxp - sinPhi * cyp + (p1.x + p2.x) * 0.5
			let cy = sinPhi * cxp + cosPhi * cyp + (p1.y + p2.y) * 0.5

			func vectorAngle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
				let dot = ux * vx + uy * vy
				let length = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
				let clamped = max(-1.0, min(1.0, length > 0 ? dot / length : 1.0))
				let sign: CGFloat = (ux * vy - uy * vx) < 0 ? -1.0 : 1.0
				return sign * acos(clamped)
			}

			let vx1 = (x1p - cxp) / rx
			let vy1 = (y1p - cyp) / ry
			let vx2 = (-x1p - cxp) / rx
			let vy2 = (-y1p - cyp) / ry

			let theta1 = vectorAngle(1.0, 0.0, vx1, vy1)
			var deltaTheta = vectorAngle(vx1, vy1, vx2, vy2)
			if !sweep && deltaTheta > 0 {
				deltaTheta -= 2.0 * .pi
			} else if sweep && deltaTheta < 0 {
				deltaTheta += 2.0 * .pi
			}

			let segments = max(1, Int(ceil(abs(deltaTheta) / (.pi / 2.0))))
			let delta = deltaTheta / CGFloat(segments)
			let alpha = (4.0 / 3.0) * tan(delta / 4.0)

			var angle = theta1
			for _ in 0..<segments {
				let nextAngle = angle + delta
				let cos1 = cos(angle)
				let sin1 = sin(angle)
				let cos2 = cos(nextAngle)
				let sin2 = sin(nextAngle)

				let e1x = cos1 - alpha * sin1
				let e1y = sin1 + alpha * cos1
				let e2x = cos2 + alpha * sin2
				let e2y = sin2 - alpha * cos2

				func mapPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
					CGPoint(
						x: cx + cosPhi * rx * x - sinPhi * ry * y,
						y: cy + sinPhi * rx * x + cosPhi * ry * y
					)
				}

				path.addCurve(
					to: mapPoint(cos2, sin2),
					control1: mapPoint(e1x, e1y),
					control2: mapPoint(e2x, e2y)
				)
				angle = nextAngle
			}
		}

		var current = CGPoint.zero
		var subpathStart = CGPoint.zero
		var lastCubicControl: CGPoint? = nil
		var lastQuadControl: CGPoint? = nil
		var command: UInt8 = 0

		while true {
			skipSeparators()
			guard index < count else { break }
			if isCommand(bytes[index]) {
				command = bytes[index]
				index += 1
			} else if command == 0 {
				break
			}

			let isRelative = command >= UInt8(ascii: "a")
			switch command {
			case UInt8(ascii: "M"), UInt8(ascii: "m"):
				guard let x = readNumber(), let y = readNumber() else { return path }
				let point = isRelative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
				path.move(to: point)
				current = point
				subpathStart = point
				lastCubicControl = nil
				lastQuadControl = nil
				command = isRelative ? UInt8(ascii: "l") : UInt8(ascii: "L")

			case UInt8(ascii: "L"), UInt8(ascii: "l"):
				guard let x = readNumber(), let y = readNumber() else { return path }
				let point = isRelative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
				path.addLine(to: point)
				current = point
				lastCubicControl = nil
				lastQuadControl = nil

			case UInt8(ascii: "H"), UInt8(ascii: "h"):
				guard let x = readNumber() else { return path }
				let point = CGPoint(x: isRelative ? current.x + x : x, y: current.y)
				path.addLine(to: point)
				current = point
				lastCubicControl = nil
				lastQuadControl = nil

			case UInt8(ascii: "V"), UInt8(ascii: "v"):
				guard let y = readNumber() else { return path }
				let point = CGPoint(x: current.x, y: isRelative ? current.y + y : y)
				path.addLine(to: point)
				current = point
				lastCubicControl = nil
				lastQuadControl = nil

			case UInt8(ascii: "C"), UInt8(ascii: "c"):
				guard let x1 = readNumber(), let y1 = readNumber(),
					  let x2 = readNumber(), let y2 = readNumber(),
					  let x = readNumber(), let y = readNumber() else { return path }
				let c1 = isRelative ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
				let c2 = isRelative ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
				let point = isRelative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
				path.addCurve(to: point, control1: c1, control2: c2)
				current = point
				lastCubicControl = c2
				lastQuadControl = nil

			case UInt8(ascii: "S"), UInt8(ascii: "s"):
				guard let x2 = readNumber(), let y2 = readNumber(),
					  let x = readNumber(), let y = readNumber() else { return path }
				let c1: CGPoint
				if let prev = lastCubicControl {
					c1 = CGPoint(x: 2.0 * current.x - prev.x, y: 2.0 * current.y - prev.y)
				} else {
					c1 = current
				}
				let c2 = isRelative ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
				let point = isRelative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
				path.addCurve(to: point, control1: c1, control2: c2)
				current = point
				lastCubicControl = c2
				lastQuadControl = nil

			case UInt8(ascii: "Q"), UInt8(ascii: "q"):
				guard let x1 = readNumber(), let y1 = readNumber(),
					  let x = readNumber(), let y = readNumber() else { return path }
				let c1 = isRelative ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
				let point = isRelative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
				path.addQuadCurve(to: point, control: c1)
				current = point
				lastQuadControl = c1
				lastCubicControl = nil

			case UInt8(ascii: "T"), UInt8(ascii: "t"):
				guard let x = readNumber(), let y = readNumber() else { return path }
				let c1: CGPoint
				if let prev = lastQuadControl {
					c1 = CGPoint(x: 2.0 * current.x - prev.x, y: 2.0 * current.y - prev.y)
				} else {
					c1 = current
				}
				let point = isRelative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
				path.addQuadCurve(to: point, control: c1)
				current = point
				lastQuadControl = c1
				lastCubicControl = nil

			case UInt8(ascii: "A"), UInt8(ascii: "a"):
				guard let rx = readNumber(), let ry = readNumber(),
					  let rotation = readNumber(),
					  let largeArc = readFlag(), let sweep = readFlag(),
					  let x = readNumber(), let y = readNumber() else { return path }
				let point = isRelative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
				addEllipticalArc(
					from: current,
					rx: rx,
					ry: ry,
					xAxisRotationDeg: rotation,
					largeArc: largeArc,
					sweep: sweep,
					to: point
				)
				current = point
				lastCubicControl = nil
				lastQuadControl = nil

			case UInt8(ascii: "Z"), UInt8(ascii: "z"):
				path.closeSubpath()
				current = subpathStart
				lastCubicControl = nil
				lastQuadControl = nil

			default:
				return path
			}
		}

		return path
	}
}
