import AppKit
import Foundation
import QuartzCore

enum SidebarCoreInvariantTests {
	static func runAll() {
		testFolderDrawerCollapseRegimeBZeroVoidAndHeadlessAnimation()
		testBottomMostTabCloseDownwardIncomingClipMask()
		testFolderPreviewOverlayScrollerStyleAndMonochromeFavicon()
		testMonochromeFaviconAdaptationInOutlineRows()
		testDownwardShadowOffsetsOnUnflippedLayers()
		testSpaceHeaderNoIconHoverZeroJumpAndInlineRenameAlignment()
		testIndentedSplitRowFullWidthAndThreePaneCompactLayout()
		testFavoritesArcAppTrayColumnFormula()
		testDarkAndColorDarkFolderIconFrontPocketHarmony()
		testCellViewDropIndicatorsAllFiveFixes()
	}

	private static func makeSpace(
		id: UUID = UUID(),
		profileID: UUID = UUID(),
		name: String = "Workspace",
		iconName: String = "terminal",
		theme: SpaceTheme = .default
	) -> SpaceRecord {
		SpaceRecord(id: id, profileID: profileID, name: name, iconName: iconName, theme: theme, sortOrder: 0)
	}

	private static func makeMonochromeFavicon(dark: Bool, size: NSSize = NSSize(width: 32, height: 32)) -> NSImage {
		let img = NSImage(size: size)
		img.lockFocus()
		NSColor.clear.setFill()
		NSRect(origin: .zero, size: size).fill()
		let fill: NSColor = dark ? NSColor(srgbRed: 0.04, green: 0.04, blue: 0.04, alpha: 1.0)
			: NSColor(srgbRed: 0.96, green: 0.96, blue: 0.96, alpha: 1.0)
		fill.setFill()
		NSBezierPath(ovalIn: NSRect(x: 5, y: 5, width: size.width - 10, height: size.height - 10)).fill()
		img.unlockFocus()
		return img
	}

	private static func makeOffscreenWindow(width: CGFloat, height: CGFloat) -> NSWindow {
		let window = NSWindow(
			contentRect: NSRect(x: -20000, y: -20000, width: width, height: height),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.orderFront(nil)
		return window
	}

	// MARK: - P0-1: Folder Drawer Collapse Regime B Zero Blank Void & Headless Execution

	static func testFolderDrawerCollapseRegimeBZeroVoidAndHeadlessAnimation() {
		let space = makeSpace()
		let topTabs = (0..<3).map { i in
			SidebarTreeNode(id: UUID(), kind: .tab, title: "Top \(i)", urlString: "https://top\(i).example/", isLive: true, depth: 0, section: .pinned)
		}
		let children = (0..<6).map { i in
			SidebarTreeNode(id: UUID(), kind: .tab, title: "Child \(i)", urlString: "https://child\(i).example/", isLive: false, depth: 1, section: .pinned)
		}
		let folderID = UUID()
		let expandedFolder = SidebarTreeNode(id: folderID, kind: .folder, title: "Projects", isCollapsed: false, isLive: false, depth: 0, section: .pinned, children: children)
		let collapsedFolder = SidebarTreeNode(id: folderID, kind: .folder, title: "Projects", isCollapsed: true, isLive: false, depth: 0, section: .pinned, children: children)
		let belowTabs = (0..<2).map { i in
			SidebarTreeNode(id: UUID(), kind: .tab, title: "Below \(i)", urlString: "https://below\(i).example/", isLive: true, depth: 0, section: .today)
		}

		let model = SidebarViewModel()
		model.update(SidebarSnapshot(
			activeItemID: topTabs[0].id,
			activeSpace: space,
			activeSpaceID: space.id,
			pinnedNodes: topTabs + [expandedFolder],
			todayNodes: belowTabs,
			animated: true
		))

		let window = makeOffscreenWindow(width: 260, height: 340)
		let container = SidebarOutlineContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 340))
		window.contentView = container
		container.bind(model: model)
		container.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()

		let outline = container.outlineView
		let folderItem = outline.nodeStore.item(for: .folder(folderID))!
		let folderRow = outline.row(forItem: folderItem)
		precondition(folderRow >= 0 && outline.isItemExpanded(folderItem), "folder must start expanded")

		// Position scroll so folder is visible and its 6 children extend past the viewport bottom
		// (visibleHeight < drawerHeight) with remainingScrollBelow < drawerHeight -> Regime B.
		let folderRect = outline.rect(ofRow: folderRow)
		let scrollY = max(0, folderRect.minY - 82)
		container.scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollY))
		container.scrollView.reflectScrolledClipView(container.scrollView.contentView)
		outline.layoutSubtreeIfNeeded()

		let expectedDrawerHeight = CGFloat(children.count) * (SidebarAppearance.rowHeight + SidebarAppearance.rowSpacing)
		let visibleHeight = SidebarFolderDrawerAnimator.visibleDrawerHeight(
			drawerHeight: expectedDrawerHeight,
			visibleRectMaxY: outline.visibleRect.maxY,
			folderRowMaxY: folderRect.maxY
		)
		precondition(visibleHeight < expectedDrawerHeight - 10,
		             "test setup must trigger partial visibility (visibleHeight=\(visibleHeight) < drawerHeight=\(expectedDrawerHeight))")

		model.update(SidebarSnapshot(
			activeItemID: topTabs[0].id,
			activeSpace: space,
			activeSpaceID: space.id,
			pinnedNodes: topTabs + [collapsedFolder],
			todayNodes: belowTabs,
			animated: true
		))
		container.syncFromModel(animated: true)

		precondition(outline.drawerAnimator.isAnimating,
		             "Folder drawer collapse must animate even in .prohibited headless mode when window is visible")
		precondition(outline.drawerAnimator.lastCollapseRegime == .nearScrollBottom,
		             "Expected Regime B (.nearScrollBottom), got \(String(describing: outline.drawerAnimator.lastCollapseRegime))")
		guard let clipView = outline.drawerAnimator.activeClipView else {
			preconditionFailure("Expected activeClipView during Regime B collapse")
		}
		precondition(abs(clipView.frame.height - expectedDrawerHeight) < 1.0,
		             "Regime B clipView must span full drawerHeight (\(expectedDrawerHeight)), got \(clipView.frame.height)")

		// Verify clipContent animation distance matches full drawerHeight and meets first lower row with zero gap.
		if let clipAnim = clipView.contentLayer.animation(forKey: "folderDrawerClip") as? CASpringAnimation,
		   let clipTo = clipAnim.toValue as? CGFloat {
			precondition(abs(clipTo + expectedDrawerHeight) < 1.0,
			             "Regime B contentLayer must translate to -drawerHeight (\(-expectedDrawerHeight)), got \(clipTo)")
		} else {
			preconditionFailure("Expected folderDrawerClip CASpringAnimation on clipView.contentLayer")
		}

		let postFolderRow = outline.row(forItem: folderItem)
		if let firstLowerRow = outline.rowView(atRow: postFolderRow + 1, makeIfNecessary: false) {
			let lowerFrom = (firstLowerRow.layer?.animation(forKey: "folderDrawerSlide") as? CASpringAnimation)?.fromValue as? CGFloat ?? 0
			let clipFrameFrom = (clipView.layer?.animation(forKey: "folderDrawerClipFrame") as? CASpringAnimation)?.fromValue as? CGFloat ?? 0
			// At any progress p in [0, 1], clipContentBottom(p) = postFolderMaxY + clipFrameFrom*(1-p) + drawerHeight*(1-p)
			// and lowerRowTop(p) = postFolderMaxY + lowerFrom*(1-p). Their difference is (lowerFrom - (clipFrameFrom + drawerHeight))*(1-p).
			let gapAtStart = abs(lowerFrom - (clipFrameFrom + expectedDrawerHeight))
			precondition(gapAtStart < 1.0,
			             "Regime B must maintain 0pt gap between collapsing children and rising lower rows (gapAtStart=\(gapAtStart))")
		}

		outline.drawerAnimator.cancelAndSnapToFinalState()
		window.orderOut(nil)
	}

	// MARK: - P0-2: Bottom-Most Active Tab Close Downward Incoming Clip Mask

	static func testBottomMostTabCloseDownwardIncomingClipMask() {
		let space = makeSpace()
		let tabs = (0..<14).map { i in
			SidebarTreeNode(id: UUID(), kind: .tab, title: "Today Tab #\(i + 1)", urlString: "https://t\(i).example/", isLive: true, depth: 0, section: .today)
		}

		let model = SidebarViewModel()
		model.update(SidebarSnapshot(
			activeItemID: tabs.last!.id,
			activeSpace: space,
			activeSpaceID: space.id,
			pinnedNodes: [],
			todayNodes: tabs,
			animated: true
		))

		let window = makeOffscreenWindow(width: 260, height: 320)
		let container = SidebarOutlineContainerView(frame: NSRect(x: 0, y: 0, width: 260, height: 320))
		window.contentView = container
		container.bind(model: model)
		container.layoutSubtreeIfNeeded()
		window.layoutIfNeeded()

		let outline = container.outlineView
		outline.allowsOffscreenAnimationForTesting = true

		// Scroll all the way to the bottom so closing #14 clamps scroll upward and slides #13 downward.
		let maxY = max(0, outline.bounds.height - container.scrollView.contentView.bounds.height)
		precondition(maxY > 80, "outline must be scrollable for bottom-close test")
		container.scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
		container.scrollView.reflectScrolledClipView(container.scrollView.contentView)
		outline.layoutSubtreeIfNeeded()

		let remaining = Array(tabs.dropLast())
		model.update(SidebarSnapshot(
			activeItemID: remaining.last!.id,
			activeSpace: space,
			activeSpaceID: space.id,
			pinnedNodes: [],
			todayNodes: remaining,
			animated: true
		))
		container.syncFromModel(animated: true)

		precondition(outline.rowAnimator.lastAnimatedRemovalCount == 1,
		             "closing bottom-most tab must spawn 1 dying ghost")
		precondition(outline.rowAnimator.lastAnimatedClippedRemovalCount == 1,
		             "closing bottom-most tab while scrolled to bottom must clip ghost against downward-sliding surviving row")
		precondition(outline.rowAnimator.activeDyingOverlayViews.count == 1)
		let ghostMask = outline.rowAnimator.activeDyingOverlayViews[0].layer?.mask
		precondition(ghostMask != nil && abs(ghostMask!.anchorPoint.y - 1.0) < 0.01,
		             "downward-sliding incoming row must attach a bottom-anchored clip mask (anchorPoint.y == 1.0)")

		outline.rowAnimator.cancelAndSnapToFinalState()
		window.orderOut(nil)
	}

	// MARK: - P0-3 + P1-1: Folder Hover Preview Overlay Scroller Style & Monochrome Favicon

	static func testFolderPreviewOverlayScrollerStyleAndMonochromeFavicon() {
		let darkMono = makeMonochromeFavicon(dark: true)
		let lightMono = makeMonochromeFavicon(dark: false)
		precondition(FavoriteFaviconColorAnalyzer.monochromeTone(for: darkMono) == .dark)
		precondition(FavoriteFaviconColorAnalyzer.monochromeTone(for: lightMono) == .light)

		let tabs = (0..<10).map { i in
			SidebarTreeNode(
				id: UUID(), kind: .tab,
				title: i == 0 ? "GitHub Repo" : (i == 1 ? "Light Mono Site" : "Tab \(i + 1)"),
				urlString: "https://example\(i).com/",
				favicon: i == 0 ? darkMono : (i == 1 ? lightMono : nil),
				isLive: true, depth: 1, section: .pinned
			)
		}
		let folder = SidebarTreeNode(id: UUID(), kind: .folder, title: "Docs", isCollapsed: true, isLive: false, depth: 0, section: .pinned, children: tabs)

		let window = makeOffscreenWindow(width: 600, height: 500)
		let overlay = SidebarFolderPreviewOverlayView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
		window.contentView = overlay
		overlay.present(folder: folder, sidebarRightX: 260, rowMidYFromTop: 180, animated: false)
		overlay.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
		overlay.layoutSubtreeIfNeeded()

		func findScrollView(in view: NSView) -> NSScrollView? {
			if let sv = view as? NSScrollView { return sv }
			for sub in view.subviews {
				if let found = findScrollView(in: sub) { return found }
			}
			return nil
		}
		guard let scrollView = findScrollView(in: overlay) else {
			preconditionFailure("Expected NSScrollView inside Folder Hover Preview with 10 tabs")
		}
		precondition(scrollView.scrollerStyle == .overlay,
		             "Folder Hover Preview NSScrollView must enforce .overlay scrollerStyle (got \(scrollView.scrollerStyle.rawValue))")
		precondition(scrollView.autohidesScrollers, "Folder Hover Preview must autohide overlay scrollers")
		let contentWidthDelta = abs(scrollView.contentView.bounds.width - scrollView.bounds.width)
		precondition(contentWidthDelta < 1.0,
		             "Overlay scroller must not reserve a ~15pt right gutter (delta=\(contentWidthDelta))")

		overlay.hide(restoreFocus: false, animated: false)
		window.orderOut(nil)
	}

	// MARK: - P1-1: Monochrome Favicon Polarity Adaptation in Outline Rows

	static func testMonochromeFaviconAdaptationInOutlineRows() {
		let darkMono = makeMonochromeFavicon(dark: true)
		let glyph = TabRowGlyphView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
		glyph.configure(
			customIconName: nil,
			favicon: darkMono,
			showsResetIcon: false,
			resetPillColor: .clear,
			tint: BrowserColors(isDark: true).tabIcon,
			isDarkSurface: true,
			monochromeInk: BrowserColors(isDark: true).tabTitleText
		)
		guard let rep = glyph.bitmapImageRepForCachingDisplay(in: glyph.bounds) else {
			preconditionFailure("Could not allocate bitmap for TabRowGlyphView")
		}
		glyph.cacheDisplay(in: glyph.bounds, to: rep)
		let centerColor = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB)
		precondition(centerColor != nil && centerColor!.alphaComponent > 0.5 && centerColor!.redComponent > 0.65,
		             "Dark monochrome favicon on dark surface must adapt to light ink (got \(String(describing: centerColor)))")
	}

	// MARK: - P1-2: Downward Shadow Offsets on Unflipped CALayers

	static func testDownwardShadowOffsetsOnUnflippedLayers() {
		let colors = BrowserColors(isDark: false)
		let fav = SidebarFavoriteItem(id: UUID(), title: "Fav", urlString: "https://example.com/", isLive: true)
		let favTile = FavoriteTileCellView(itemID: fav.id)
		favTile.frame = NSRect(x: 0, y: 0, width: 64, height: 48)
		favTile.configure(
			item: fav, isPlaceholderSlot: false, colors: colors,
			isActive: true, isHighlightedActive: true, isDraggedElsewhere: false,
			isHiddenForLanding: false, isHovered: false, isDraggable: true,
			isLiveSidebarItem: true, animated: false
		)
		favTile.layoutSubtreeIfNeeded()
		precondition((favTile.layer?.shadowOffset.height ?? 0) < 0,
		             "FavoriteTileCellView shadowOffset.height must be negative (downward), got \(String(describing: favTile.layer?.shadowOffset))")

		let tabNode = SidebarTreeNode(id: UUID(), kind: .tab, title: "Active Tab", urlString: "https://example.com/", isLive: true, depth: 0, section: .today)
		let ctx = makeRenderContext(activeItemID: tabNode.id, commandBarFocusTarget: .none, colors: colors)
		let tabCell = SidebarTabRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		tabCell.configure(node: tabNode, context: ctx, isHovered: false)
		tabCell.layoutSubtreeIfNeeded()
		let tabPill = tabCell.subviews.first { $0.layer?.shadowOpacity ?? 0 > 0 }
		precondition(tabPill != nil && (tabPill!.layer?.shadowOffset.height ?? 0) < 0,
		             "Active SidebarTabRowCellView pill shadow must cast downward (height < 0)")

		let slot = SidebarSplitSlotView(itemID: tabNode.id)
		slot.frame = NSRect(x: 0, y: 0, width: 110, height: 32)
		slot.configure(node: tabNode, groupID: UUID(), paneCount: 2, context: ctx, isHovered: false, isRightClickHighlighted: false)
		slot.layoutSubtreeIfNeeded()
		precondition((slot.layer?.shadowOffset.height ?? 0) < 0,
		             "Active SidebarSplitSlotView shadow must cast downward (height < 0)")

		let newTabCtx = makeRenderContext(activeItemID: nil, commandBarFocusTarget: .newTab, colors: colors)
		let newTabCell = SidebarNewTabRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		newTabCell.configure(context: newTabCtx, isHovered: false)
		newTabCell.layoutSubtreeIfNeeded()
		let newTabPill = newTabCell.subviews.first { $0.layer?.shadowOpacity ?? 0 > 0 }
		precondition(newTabPill != nil && (newTabPill!.layer?.shadowOffset.height ?? 0) < 0,
		             "Focused SidebarNewTabRowCellView pill shadow must cast downward (height < 0)")
	}

	// MARK: - P1-3 & P1-7: Zero Space Header Hover Jump & Inline Rename Baseline Alignment

	static func testSpaceHeaderNoIconHoverZeroJumpAndInlineRenameAlignment() {
		let space = makeSpace(name: "Personal", iconName: "")
		let pinned = SidebarTreeNode(id: UUID(), kind: .tab, title: "Pinned", urlString: "https://p.example/", isLive: true, section: .pinned)
		let model = SidebarViewModel()
		model.update(SidebarSnapshot(
			activeItemID: pinned.id,
			activeSpace: space,
			activeSpaceID: space.id,
			pinnedNodes: [pinned],
			animated: false
		))

		let window = makeOffscreenWindow(width: 280, height: 120)
		let header = SpaceHeaderView(frame: NSRect(x: 0, y: 0, width: 260, height: SpaceHeaderView.rowHeight))
		window.contentView = header
		header.bind(model: model)
		header.layoutSubtreeIfNeeded()

		let restingTitleX = header.titleLabel.frame.minX
		header.setHoveredForTesting(true)
		let hoveredTitleX = header.titleLabel.frame.minX
		precondition(abs(restingTitleX - hoveredTitleX) < 0.01,
		             "SpaceHeaderView title must not jump on hover when Space has no icon (resting=\(restingTitleX), hovered=\(hoveredTitleX))")

		header.beginRenameForActiveSpace()
		header.layoutSubtreeIfNeeded()
		precondition(header.titleLabel.frame.minY == header.inlineRenameField.frame.minY
			&& header.titleLabel.frame.height == header.inlineRenameField.frame.height,
			"SpaceHeaderView inlineRenameField must match titleLabel vertical frame exactly")
		precondition(header.doneButton.frame.minY == header.inlineRenameField.frame.minY,
		             "SpaceHeaderView Done button must align vertically with inlineRenameField")
		header.cancelInlineRename()
		window.orderOut(nil)

		// Also verify Tab, Folder, and SplitSlot inlineRenameField match titleLabel vertical frame.
		let ctx = makeRenderContext(activeItemID: pinned.id, commandBarFocusTarget: .none, colors: BrowserColors(isDark: false))
		let tabCell = SidebarTabRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		tabCell.configure(node: pinned, context: ctx, isHovered: false)
		tabCell.layoutSubtreeIfNeeded()
		let tabTitleField = findTitleLabel(in: tabCell)
		precondition(tabTitleField != nil && tabTitleField!.frame == tabCell.inlineRenameField.frame,
		             "SidebarTabRowCellView inlineRenameField must match single-line titleLabel frame")

		let folderNode = SidebarTreeNode(id: UUID(), kind: .folder, title: "Docs", isCollapsed: true, isLive: false, depth: 0, section: .pinned)
		let folderCell = SidebarFolderRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		folderCell.configure(node: folderNode, context: ctx, isHovered: false)
		folderCell.layoutSubtreeIfNeeded()
		let folderTitleField = findTitleLabel(in: folderCell)
		precondition(folderTitleField != nil && folderTitleField!.frame == folderCell.inlineRenameField.frame,
		             "SidebarFolderRowCellView inlineRenameField must match titleLabel frame")
	}

	private static func findTitleLabel(in view: NSView) -> NSTextField? {
		for sub in view.subviews {
			if let tf = sub as? NSTextField, !(tf is OmnibarNSTextField), !tf.isEditable, !tf.stringValue.isEmpty {
				return tf
			}
			if let found = findTitleLabel(in: sub) { return found }
		}
		return nil
	}

	// MARK: - P1-4 & P1-5: Indented Split Row Full-Width Pill & 3-Pane Centered Icons

	static func testIndentedSplitRowFullWidthAndThreePaneCompactLayout() {
		let colors = BrowserColors(isDark: false)
		let gid2 = UUID()
		let n1 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Split Alpha", urlString: "https://a.example/", isLive: true, depth: 2, section: .pinned, splitGroupID: gid2, splitOrder: 0)
		let n2 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Split Beta", urlString: "https://b.example/", isLive: true, depth: 2, section: .pinned, splitGroupID: gid2, splitOrder: 1)
		let ctx = makeRenderContext(activeItemID: n1.id, commandBarFocusTarget: .none, colors: colors)

		let splitCell = SidebarSplitRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		splitCell.configure(groupID: gid2, nodes: [n1, n2], depth: 2, context: ctx)
		splitCell.layoutSubtreeIfNeeded()
		let outerPad = SidebarAppearance.outerHorizontalPadding
		guard let containerView = splitCell.subviews.first(where: { $0.layer?.cornerRadius == SidebarAppearance.rowRadius }) else {
			preconditionFailure("Expected full-width containerView inside SidebarSplitRowCellView")
		}
		precondition(abs(containerView.frame.minX - outerPad) < 0.01
			&& abs(containerView.frame.width - (240 - outerPad * 2)) < 0.01,
			"Indented Split Row must keep full-width pill container (got \(containerView.frame))")

		// 3-Pane Split Row: inactive slots center favicon; active unhovered slot at 240pt shows readable title;
		// tight hovered slot hides bare "...".
		let gid3 = UUID()
		let p1 = SidebarTreeNode(id: UUID(), kind: .tab, title: "GitHub", urlString: "https://github.com/", isLive: true, depth: 0, section: .today, splitGroupID: gid3, splitOrder: 0)
		let p2 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Linear", urlString: "https://linear.app/", isLive: true, depth: 0, section: .today, splitGroupID: gid3, splitOrder: 1)
		let p3 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Docs", urlString: "https://docs.example/", isLive: true, depth: 0, section: .today, splitGroupID: gid3, splitOrder: 2)
		let ctx3 = makeRenderContext(activeItemID: p1.id, commandBarFocusTarget: .none, colors: colors)

		let split3 = SidebarSplitRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		split3.configure(groupID: gid3, nodes: [p1, p2, p3], depth: 0, context: ctx3)
		split3.layoutSubtreeIfNeeded()

		let slot1 = split3.slotView(for: p1.id)!
		let slot2 = split3.slotView(for: p2.id)!
		let slot2Glyph = slot2.subviews.first { $0 is TabRowGlyphView }!
		precondition(abs(slot2Glyph.frame.midX - slot2.bounds.midX) <= 1.0,
		             "Inactive icon-only 3-pane split slot must center favicon (glyphMidX=\(slot2Glyph.frame.midX), slotMidX=\(slot2.bounds.midX))")
		let slot1Title = slot1.subviews.compactMap { $0 as? NSTextField }.first { !($0 is OmnibarNSTextField) }!
		precondition(!slot1Title.isHidden && slot1Title.frame.width >= 26,
		             "Active unhovered 3-pane slot at 240pt must show readable title (hidden=\(slot1Title.isHidden), w=\(slot1Title.frame.width))")

		// Hovering slot1 at 240pt exposes close button -> tight remaining width hides bare "..." cleanly.
		slot1.setHovered(true, faviconHovered: false)
		slot1.layoutSubtreeIfNeeded()
		precondition(slot1Title.isHidden || slot1Title.frame.width >= 26,
		             "Hovered 3-pane slot must never squeeze title below readable threshold (hidden=\(slot1Title.isHidden), w=\(slot1Title.frame.width))")
	}

	// MARK: - P1-6: Arc Exact AppTray Favorites Column Formula

	static func testFavoritesArcAppTrayColumnFormula() {
		precondition(FavoritesCollectionView.gridColumnCount == 4, "maxColumns must match Arc's 4")
		precondition(FavoritesCollectionView.minTileWidth == 47.0, "minTileWidth must match Arc's 47pt")

		// Narrow sidebar 188pt -> containerWidth 172pt: fits 3 columns (52pt/tile) instead of premature 2.
		precondition(FavoritesCollectionView.columnCount(for: 172) == 3)
		precondition(FavoritesCollectionView.columnCount(for: 3, containerWidth: 172) == 3)
		precondition(FavoritesCollectionView.columnCount(for: 6, containerWidth: 172) == 3)
		precondition(FavoritesCollectionView.columnCount(for: 9, containerWidth: 172) == 3)
		precondition(FavoritesCollectionView.columnCount(for: 4, containerWidth: 172) == 2)

		// Boundary checks: 157pt -> 3 cols, 156pt -> 2 cols; 212pt -> 4 cols, 211pt -> 3 cols.
		precondition(FavoritesCollectionView.columnCount(for: 157) == 3)
		precondition(FavoritesCollectionView.columnCount(for: 156) == 2)
		precondition(FavoritesCollectionView.columnCount(for: 212) == 4)
		precondition(FavoritesCollectionView.columnCount(for: 211) == 3)

		// Standard sidebar 260pt -> containerWidth 244pt: up to 4 balanced columns.
		let expected244: [Int: Int] = [1: 1, 2: 2, 3: 3, 4: 4, 5: 3, 6: 3, 7: 4, 8: 4, 9: 3, 10: 4, 11: 4, 12: 4]
		for (count, expectedCols) in expected244 {
			let cols = FavoritesCollectionView.columnCount(for: count, containerWidth: 244)
			precondition(cols == expectedCols, "244pt container with \(count) items expected \(expectedCols) cols, got \(cols)")
		}
	}

	// MARK: - P1-8: Harmonious Dark/ColorDark 3D Folder Icon Front Pocket

	static func testDarkAndColorDarkFolderIconFrontPocketHarmony() {
		let indigoTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.16, green: 0.12, blue: 0.36, alpha: 1.0)],
			appearance: "dark"
		)
		let icon = ArcFolderIconNSView(frame: NSRect(x: 0, y: 0, width: 17, height: 17))
		icon.colors = BrowserColors(isDark: true)
		icon.theme = indigoTheme
		icon.layoutSubtreeIfNeeded()

		guard let rep = icon.bitmapImageRepForCachingDisplay(in: icon.bounds) else {
			preconditionFailure("Could not allocate bitmap for ArcFolderIconNSView")
		}
		icon.cacheDisplay(in: icon.bounds, to: rep)
		// Sample center of front pocket (~65% down from top).
		let sampleY = Int(Double(rep.pixelsHigh) * 0.65)
		let sampleX = rep.pixelsWide / 2
		guard let color = rep.colorAt(x: sampleX, y: sampleY)?.usingColorSpace(.sRGB) else {
			preconditionFailure("Could not sample front pocket pixel")
		}
		// Must not be opaque pitch-black (white 0.05) and must carry indigo blue harmony (blue > red).
		precondition(color.blueComponent > color.redComponent + 0.05 && color.blueComponent > 0.16,
		             "ColorDark 3D folder front pocket must harmonize with indigo theme instead of pitch-black (got \(color))")
	}

	// MARK: - All 5 Cell-View Drop Indicators

	static func testCellViewDropIndicatorsAllFiveFixes() {
		let colors = BrowserColors(isDark: false)

		// 1. SplitRow .after(nodes[0].id) AND .after(nodes[1].id) both show bottomInsertionLine.
		let gid = UUID()
		let s0 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Left", urlString: "https://l.example/", isLive: true, depth: 0, section: .today, splitGroupID: gid, splitOrder: 0)
		let s1 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Right", urlString: "https://r.example/", isLive: true, depth: 0, section: .today, splitGroupID: gid, splitOrder: 1)
		let splitCell = SidebarSplitRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		for targetID in [s0.id, s1.id] {
			let ctxAfter = makeRenderContext(activeItemID: nil, commandBarFocusTarget: .none, colors: colors, dropTarget: .after(targetID), hasActiveDrag: true)
			splitCell.configure(groupID: gid, nodes: [s0, s1], depth: 0, context: ctxAfter)
			splitCell.layoutSubtreeIfNeeded()
			let lines = splitCell.subviews.compactMap { $0 as? SidebarInsertionLineView }
			precondition(lines.count == 2 && lines[0].isHidden && !lines[1].isHidden,
			             "SidebarSplitRowCellView must show bottomInsertionLine for .after(\(targetID))")
		}

		// 2. Empty Today drop indicator on SidebarNewTabRowCellView.
		let newTabCell = SidebarNewTabRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		let emptyTodayCtx = makeRenderContext(
			activeItemID: nil, commandBarFocusTarget: .none, colors: colors,
			dropTarget: .endOfSection(.today, parentFolderID: nil), hasActiveDrag: true, todayCount: 0
		)
		newTabCell.configure(context: emptyTodayCtx, isHovered: false)
		newTabCell.layoutSubtreeIfNeeded()
		let newTabLine = newTabCell.subviews.compactMap { $0 as? SidebarInsertionLineView }.first
		precondition(newTabLine != nil && !newTabLine!.isHidden,
		             "Empty Today drop (.endOfSection(.today, nil)) must show insertion line on SidebarNewTabRowCellView")

		// 3. Single-tab left-22% split preview renders ghost slot on LEFT when slotIndex == 0, RIGHT when slotIndex == 1.
		let tabNode = SidebarTreeNode(id: UUID(), kind: .tab, title: "Docs", urlString: "https://docs.example/", isLive: true, depth: 0, section: .today)
		let tabCell = SidebarTabRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		let leftSplitCtx = makeRenderContext(activeItemID: nil, commandBarFocusTarget: .none, colors: colors, dropTarget: .splitAt(targetID: tabNode.id, slotIndex: 0), hasActiveDrag: true)
		tabCell.configure(node: tabNode, context: leftSplitCtx, isHovered: false)
		tabCell.layoutSubtreeIfNeeded()
		let pill = tabCell.subviews.first { $0.layer?.cornerRadius == SidebarAppearance.rowRadius }!
		let leftPreviewSlot = pill.subviews.first { !$0.isHidden && $0.layer?.borderWidth == 0.75 }!
		precondition(leftPreviewSlot.frame.midX < pill.bounds.midX,
		             "slotIndex == 0 must render split preview ghost slot on LEFT half (midX=\(leftPreviewSlot.frame.midX), pillMidX=\(pill.bounds.midX))")

		let rightSplitCtx = makeRenderContext(activeItemID: nil, commandBarFocusTarget: .none, colors: colors, dropTarget: .splitAt(targetID: tabNode.id, slotIndex: 1), hasActiveDrag: true)
		tabCell.configure(node: tabNode, context: rightSplitCtx, isHovered: false)
		tabCell.layoutSubtreeIfNeeded()
		precondition(leftPreviewSlot.frame.midX > pill.bounds.midX,
		             "slotIndex == 1 must render split preview ghost slot on RIGHT half (midX=\(leftPreviewSlot.frame.midX), pillMidX=\(pill.bounds.midX))")

		// 4. Crisp non-jumping insertion line seam between row N (.after) and row N+1 (.before).
		let space = makeSpace()
		let t0 = SidebarTreeNode(id: UUID(), kind: .tab, title: "One", urlString: "https://1.example/", isLive: true, depth: 0, section: .pinned)
		let t1 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Two", urlString: "https://2.example/", isLive: true, depth: 0, section: .pinned)
		let t2 = SidebarTreeNode(id: UUID(), kind: .tab, title: "Three", urlString: "https://3.example/", isLive: true, depth: 0, section: .pinned)
		let model = SidebarViewModel()
		model.update(SidebarSnapshot(activeSpace: space, activeSpaceID: space.id, pinnedNodes: [t0, t1, t2], animated: false))
		let outlineContainer = SidebarOutlineContainerView(frame: NSRect(x: 0, y: 0, width: 240, height: 300))
		outlineContainer.bind(model: model)
		outlineContainer.layoutSubtreeIfNeeded()
		let ov = outlineContainer.outlineView
		let r0 = ov.row(forItem: ov.nodeStore.item(for: .tab(t0.id))!)
		let r1 = ov.row(forItem: ov.nodeStore.item(for: .tab(t1.id))!)
		let c0 = ov.view(atColumn: 0, row: r0, makeIfNecessary: true) as! SidebarTabRowCellView
		let c1 = ov.view(atColumn: 0, row: r1, makeIfNecessary: true) as! SidebarTabRowCellView
		c0.layoutSubtreeIfNeeded(); c1.layoutSubtreeIfNeeded()
		let c0BottomLine = c0.subviews.compactMap { $0 as? SidebarInsertionLineView }[1]
		let c1TopLine = c1.subviews.compactMap { $0 as? SidebarInsertionLineView }[0]
		let yAfterRow0 = ov.rect(ofRow: r0).minY + c0BottomLine.frame.midY
		let yBeforeRow1 = ov.rect(ofRow: r1).minY + c1TopLine.frame.midY
		precondition(abs(yAfterRow0 - yBeforeRow1) < 0.01,
		             "Insertion line must not jump across adjacent row seams (after0=\(yAfterRow0), before1=\(yBeforeRow1))")

		// 5. Folder .intoFolder hover ring.
		let folderNode = SidebarTreeNode(id: UUID(), kind: .folder, title: "Projects", isCollapsed: true, isLive: false, depth: 0, section: .pinned)
		let folderCell = SidebarFolderRowCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 41))
		let intoCtx = makeRenderContext(activeItemID: nil, commandBarFocusTarget: .none, colors: colors, dropTarget: .intoFolder(folderNode.id), hasActiveDrag: true)
		folderCell.configure(node: folderNode, context: intoCtx, isHovered: false)
		folderCell.layoutSubtreeIfNeeded()
		let folderPill = folderCell.subviews.first { $0.layer?.cornerRadius == SidebarAppearance.rowRadius }!
		precondition((folderPill.layer?.borderWidth ?? 0) >= 1.0 && folderPill.layer?.borderColor != nil,
		             "Folder .intoFolder drop target must render a visible hover ring")
	}

	private static func makeRenderContext(
		activeItemID: UUID?,
		commandBarFocusTarget: CommandBarFocusTarget,
		colors: BrowserColors,
		theme: SpaceTheme = .default,
		dropTarget: SidebarDropTarget? = nil,
		hasActiveDrag: Bool = false,
		todayCount: Int = 2
	) -> SidebarOutlineRenderContext {
		SidebarOutlineRenderContext(
			theme: theme,
			colors: colors,
			insertionStrokeColor: SidebarInsertionMarker.resolvedStrokeNSColor(colors: colors, theme: theme) ?? colors.text,
			activeItemID: activeItemID,
			commandBarFocusTarget: commandBarFocusTarget,
			dropTarget: dropTarget,
			draggedItemID: hasActiveDrag ? UUID() : nil,
			landingHiddenItemID: nil,
			hoveredPreviewFolderID: nil,
			highlightedTarget: nil,
			activeInlineRenameItemID: nil,
			isDeveloperModeEnabled: false,
			isFrozenSnapshot: false,
			isSpaceSlideActive: false,
			hasActiveDrag: hasActiveDrag,
			isSidebarHovered: false,
			todayCount: todayCount,
			clearPresentation: SidebarViewModel.TodayClearPresentation(mode: .hidden)
		)
	}
}
