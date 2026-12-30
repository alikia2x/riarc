import AppKit
import Foundation

private final class Phase2BDelegateSpy: SidebarActionDelegate {
	var selectedItemIDs: [UUID] = []
	var closedItemIDs: [UUID] = []
	var resetToAnchorItemIDs: [UUID] = []
	var openInSplitItemIDs: [UUID] = []
	var openInPeekItemIDs: [UUID] = []
	var toggledMuteItemIDs: [UUID] = []
	var toggledPinnedCollapseSpaceIDs: [UUID] = []
	var renamedSpaces: [(UUID, String)] = []

	func sidebarPerform(_ command: BrowserCommand) {}
	func sidebarSelectItem(_ itemID: UUID) { selectedItemIDs.append(itemID) }
	func sidebarCloseItem(_ itemID: UUID) { closedItemIDs.append(itemID) }
	func sidebarResetToAnchor(_ itemID: UUID) { resetToAnchorItemIDs.append(itemID) }
	func sidebarOpenInSplitView(_ itemID: UUID) { openInSplitItemIDs.append(itemID) }
	func sidebarOpenInPeek(_ itemID: UUID) { openInPeekItemIDs.append(itemID) }
	func sidebarToggleMute(_ itemID: UUID) { toggledMuteItemIDs.append(itemID) }
	func sidebarTogglePinnedSectionCollapsed(_ spaceID: UUID) { toggledPinnedCollapseSpaceIDs.append(spaceID) }
	func sidebarRenameSpace(_ spaceID: UUID, name: String) { renamedSpaces.append((spaceID, name)) }
}

enum Phase2BFavoritesAndHeaderTests {
	static func runAll() {
		testFavoritesThreeColumnCapAndBalancedRowsForOneThroughNine()
		testFavoritesCollectionViewDeferredActivationDragThresholdModifiersMiddleClickAndReset()
		testFavoritesCollectionViewFramePublishingAndContextMenu()
		testSpaceHeaderFullRowClickHoverPillAndHideToggle()
		testSpaceHeaderInlineRenameAndCJKIMECompositionGuard()
	}

	private static func makeSpace(
		id: UUID = UUID(),
		profileID: UUID = UUID(),
		name: String = "Dev",
		iconName: String = "terminal",
		theme: SpaceTheme = .default
	) -> SpaceRecord {
		SpaceRecord(
			id: id,
			profileID: profileID,
			name: name,
			iconName: iconName,
			theme: theme,
			sortOrder: 0,
			activeItemID: nil
		)
	}

	// MARK: - 1. Arc AppTray Max-4-Column Layout Math (1..9 Favorites)

	static func testFavoritesThreeColumnCapAndBalancedRowsForOneThroughNine() {
		// Updated from legacy 3-column cap to Arc's disassembled AppTray formula:
		// minTileWidth = 47pt, spacing = 8pt, maxCols = 4.
		precondition(FavoritesCollectionView.gridColumnCount == 4, "gridColumnCount must match Arc's AppTray max of 4")

		let widths: [CGFloat] = [100, 170, 220, 260, 320, 420]
		for width in widths {
			for count in 1...9 {
				let cols = FavoritesCollectionView.columnCount(for: count, containerWidth: width)
				precondition(cols >= 1 && cols <= 4, "column count must stay in 1...4 (count=\(count), width=\(width), got \(cols))")

				let frames = FavoritesCollectionView.slotFrames(count: count, containerWidth: width)
				precondition(frames.count == count)

				var rowCounts: [Int: Int] = [:]
				for i in 0..<frames.count {
					rowCounts[Int(round(frames[i].minY)), default: 0] += 1
					for j in (i + 1)..<frames.count {
						precondition(!frames[i].intersects(frames[j]), "favorite slot frames must never overlap")
					}
				}
				precondition(rowCounts.values.allSatisfy { $0 <= 4 }, "no row may ever exceed 4 tiles")
			}
		}

		// Standard/wide width (300pt, widthCapacity = 4) balanced expectations for 1..9 items
		let expectedWide: [Int: Int] = [1: 1, 2: 2, 3: 3, 4: 4, 5: 3, 6: 3, 7: 4, 8: 4, 9: 3]
		for count in 1...9 {
			let cols = FavoritesCollectionView.columnCount(for: count, containerWidth: 300)
			precondition(cols == expectedWide[count]!, "300pt container with \(count) items expected \(expectedWide[count]!) cols, got \(cols)")
		}
	}

	// MARK: - 2. FavoritesCollectionView Mouse Tracking, Drag Threshold, Modifiers & Middle-Click

	static func testFavoritesCollectionViewDeferredActivationDragThresholdModifiersMiddleClickAndReset() {
		let space = makeSpace()
		let favA = SidebarFavoriteItem(
			id: UUID(),
			title: "ChatGPT",
			urlString: "https://chatgpt.com/c/123",
			anchorURL: "https://chatgpt.com/",
			isLive: true,
			isAwayFromAnchor: true
		)
		let favB = SidebarFavoriteItem(
			id: UUID(),
			title: "Google",
			urlString: "https://google.com/",
			anchorURL: "https://google.com/",
			isLive: true,
			isAwayFromAnchor: false
		)
		let favIdle = SidebarFavoriteItem(
			id: UUID(),
			title: "Idle",
			urlString: "https://idle.example/",
			anchorURL: "https://idle.example/",
			isLive: false,
			isAwayFromAnchor: false
		)

		let spy = Phase2BDelegateSpy()
		let model = SidebarViewModel()
		model.delegate = spy
		model.update(
			SidebarSnapshot(
				activeItemID: favA.id,
				hasActiveLiveTab: true,
				activeSpace: space,
				activeSpaceID: space.id,
				favorites: [favA, favB, favIdle],
				animated: false
			)
		)

		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 300, height: 400),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let grid = FavoritesCollectionView(frame: NSRect(x: 0, y: 0, width: 260, height: 80))
		window.contentView = grid
		grid.bind(model: model, availableWidth: 260)
		grid.layoutSubtreeIfNeeded()

		precondition(grid.refusesFirstResponder && !grid.acceptsFirstResponder,
		             "FavoritesCollectionView must refuse first responder so clicking never steals web focus")
		precondition(grid.acceptsFirstMouse(for: nil),
		             "FavoritesCollectionView must accept first mouse to preserve inactive-window middle-click")

		let slotRects = FavoritesCollectionView.slotFrames(count: 3, containerWidth: grid.containerWidth)
		let centerA = NSPoint(x: FavoritesCollectionView.horizontalPadding + slotRects[0].midX, y: slotRects[0].midY)
		let centerB = NSPoint(x: FavoritesCollectionView.horizontalPadding + slotRects[1].midX, y: slotRects[1].midY)
		let centerIdle = NSPoint(x: FavoritesCollectionView.horizontalPadding + slotRects[2].midX, y: slotRects[2].midY)

		// 1. Deferred activation: mouseDown alone must NOT activate; mouseUp with <4pt activates once.
		precondition(grid.handleLeftMouseDown(at: centerB, clickCount: 1))
		precondition(spy.selectedItemIDs.isEmpty, "left-click activation must defer until mouseUp")
		grid.handleLeftMouseDragged(to: NSPoint(x: centerB.x + 2.0, y: centerB.y + 1.5))
		precondition(grid.handleLeftMouseUp(at: NSPoint(x: centerB.x + 2.0, y: centerB.y + 1.5), clickCount: 1))
		precondition(spy.selectedItemIDs == [favB.id], "sub-4pt mouseUp must activate clicked Favorite")

		// 2. Dragging >= 4pt must cancel deferred mouseUp activation even if released back near start.
		precondition(grid.handleLeftMouseDown(at: centerB, clickCount: 1))
		grid.handleLeftMouseDragged(to: NSPoint(x: centerB.x + 5.0, y: centerB.y))
		precondition(!grid.handleLeftMouseUp(at: centerB, clickCount: 1),
		             "dragging >= 4pt must suppress Favorite activation on mouseUp")
		precondition(spy.selectedItemIDs == [favB.id])

		// 3. Double-click on Favorite away from anchor resets to anchorURL.
		precondition(grid.handleLeftMouseDown(at: centerA, clickCount: 2))
		precondition(grid.handleLeftMouseUp(at: centerA, clickCount: 2))
		precondition(spy.resetToAnchorItemIDs == [favA.id],
		             "double-clicking a Favorite navigated away from its anchor must reset to anchorURL")

		// Double-click on Favorite already at anchor selects normally.
		precondition(grid.handleLeftMouseDown(at: centerB, clickCount: 2))
		precondition(grid.handleLeftMouseUp(at: centerB, clickCount: 2))
		precondition(spy.resetToAnchorItemIDs == [favA.id] && spy.selectedItemIDs == [favB.id, favB.id])

		// 4. Option+Click opens in Split; Shift+Click opens in Peek.
		precondition(grid.handleLeftMouseDown(at: centerB, clickCount: 1, modifierFlags: [.option]))
		precondition(grid.handleLeftMouseUp(at: centerB, clickCount: 1, modifierFlags: [.option]))
		precondition(spy.openInSplitItemIDs == [favB.id], "Option+Click on Favorite must open in Split")

		precondition(grid.handleLeftMouseDown(at: centerA, clickCount: 1, modifierFlags: [.shift]))
		precondition(grid.handleLeftMouseUp(at: centerA, clickCount: 1, modifierFlags: [.shift]))
		precondition(spy.openInPeekItemIDs == [favA.id], "Shift+Click on Favorite must open in Peek")

		// 5. Middle-click (otherMouseDown + otherMouseUp button 2) closes live Favorite WebContents;
		//    unloaded Favorite is safely ignored; button 3 is ignored; releasing on a different tile cancels.
		precondition(grid.handleMiddleMouseDown(at: centerA, buttonNumber: 2))
		precondition(grid.handleMiddleMouseUp(at: centerA, buttonNumber: 2))
		precondition(spy.closedItemIDs == [favA.id], "middle-click must unload/close live Favorite webContents")

		precondition(grid.handleMiddleMouseDown(at: centerIdle, buttonNumber: 2))
		precondition(grid.handleMiddleMouseUp(at: centerIdle, buttonNumber: 2))
		precondition(spy.closedItemIDs == [favA.id], "middle-clicking an unloaded Favorite must be a no-op")

		precondition(!grid.handleMiddleMouseDown(at: centerB, buttonNumber: 3))
		precondition(grid.handleMiddleMouseDown(at: centerB, buttonNumber: 2))
		precondition(!grid.handleMiddleMouseUp(at: centerA, buttonNumber: 2),
		             "releasing middle-click on a different tile must cancel")
		precondition(spy.closedItemIDs == [favA.id])
	}

	// MARK: - 3. Favorites Frame Publishing & Native Context Menu

	static func testFavoritesCollectionViewFramePublishingAndContextMenu() {
		let space = makeSpace()
		let favA = SidebarFavoriteItem(id: UUID(), title: "Docs", urlString: "https://docs.example/", anchorURL: "https://docs.example/", isLive: true)
		let favB = SidebarFavoriteItem(id: UUID(), title: "Mail", urlString: "https://mail.example/", anchorURL: "https://mail.example/", isLive: true)

		let model = SidebarViewModel()
		model.update(SidebarSnapshot(activeItemID: favA.id, hasActiveLiveTab: true, activeSpace: space, activeSpaceID: space.id, favorites: [favA, favB], animated: false))

		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 300, height: 400),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let grid = FavoritesCollectionView(frame: NSRect(x: 0, y: 0, width: 260, height: 80))
		window.contentView = grid
		grid.bind(model: model, availableWidth: 260)
		grid.layoutSubtreeIfNeeded()

		precondition(model.favoriteTileFramesInSidebar.count == 2,
		             "FavoritesCollectionView must publish top-down tile frames to model")
		let frameA = model.favoriteTileFramesInSidebar[favA.id]!
		let frameB = model.favoriteTileFramesInSidebar[favB.id]!
		precondition(frameA.minX < frameB.minX && abs(frameA.minY - frameB.minY) < 0.5)
		precondition(grid.favoriteSlotGeometries().count == 2)

		let menuEvent = NSEvent.mouseEvent(
			with: .rightMouseDown,
			location: grid.convert(NSPoint(x: frameA.midX, y: frameA.midY), to: nil),
			modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: 1,
			clickCount: 1,
			pressure: 1.0
		)!
		let menu = grid.menu(for: menuEvent)
		precondition(menu != nil, "right-clicking a Favorite tile must build a native NSMenu")
		let titles = Set(menu!.items.map(\.title))
		precondition(titles.contains("Rename…") && titles.contains("Change Icon…") && titles.contains("Remove Favorite"))
	}

	// MARK: - 4. SpaceHeaderView Full-Row Click, Hover Pill & Hide Toggle

	static func testSpaceHeaderFullRowClickHoverPillAndHideToggle() {
		let space = makeSpace(name: "Dev", iconName: "terminal")
		let pinnedTab = SidebarTreeNode(id: UUID(), kind: .tab, title: "Repo", urlString: "https://github.com/", isLive: true, section: .pinned)
		let spy = Phase2BDelegateSpy()
		let model = SidebarViewModel()
		model.delegate = spy
		model.update(
			SidebarSnapshot(
				activeItemID: pinnedTab.id,
				hasActiveLiveTab: true,
				activeSpace: space,
				activeSpaceID: space.id,
				pinnedNodes: [pinnedTab],
				animated: false
			)
		)

		let window = HeadlessTestWindow(
			contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let header = SpaceHeaderView(frame: NSRect(x: 0, y: 0, width: 260, height: SpaceHeaderView.rowHeight))
		window.contentView = header
		header.bind(model: model)
		header.layoutSubtreeIfNeeded()

		// Resting state: no hover pill fill, ellipsis hidden.
		precondition(!header.isPillHoverFillVisible && header.ellipsisButton.isHidden,
		             "resting SpaceHeaderView must hide hover pill and trailing ellipsis")

		// Hover state: full-width hover pill active and ellipsis visible.
		header.setHoveredForTesting(true)
		precondition(header.isPillHoverFillVisible && !header.ellipsisButton.isHidden,
		             "hovered SpaceHeaderView must show full-width hover pill and trailing ellipsis")

		// Clicking trailing ellipsis area must NOT toggle pinned collapse.
		let ellipsisCenter = NSPoint(x: header.ellipsisButton.frame.midX, y: header.ellipsisButton.frame.midY)
		precondition(!header.handleHeaderClick(atPointInPill: ellipsisCenter, clickCount: 1))
		precondition(spy.toggledPinnedCollapseSpaceIDs.isEmpty)

		// Single-clicking anywhere else on the header row toggles pinned collapse immediately.
		let middlePoint = NSPoint(x: header.pillView.bounds.midX, y: header.pillView.bounds.midY)
		precondition(header.handleHeaderClick(atPointInPill: middlePoint, clickCount: 1))
		precondition(spy.toggledPinnedCollapseSpaceIDs == [space.id],
		             "single-click anywhere on SpaceHeaderView outside ellipsis must toggle pinned collapse")

		// Hide Space Header toggle hides pill and reports 0 preferred height.
		model.toggleSpaceHeaderHidden(space.id)
		header.syncFromModel()
		precondition(header.pillView.isHidden && SpaceHeaderView.preferredHeight(for: model) == 0,
		             "Hide Space Header must hide pill content and collapse row height to 0")
		model.toggleSpaceHeaderHidden(space.id)
		header.syncFromModel()
		precondition(!header.pillView.isHidden && SpaceHeaderView.preferredHeight(for: model) == SpaceHeaderView.rowHeight)
	}

	// MARK: - 5. SpaceHeaderView Borderless Inline Rename & CJK IME Guard

	static func testSpaceHeaderInlineRenameAndCJKIMECompositionGuard() {
		let space = makeSpace(name: "Explore", iconName: "globe")
		let spy = Phase2BDelegateSpy()
		let model = SidebarViewModel()
		model.delegate = spy
		model.update(
			SidebarSnapshot(
				activeSpace: space,
				activeSpaceID: space.id,
				animated: false
			)
		)

		let window = ArcWindow()
		let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
		window.contentView = container
		let header = SpaceHeaderView(frame: NSRect(x: 0, y: 40, width: 260, height: SpaceHeaderView.rowHeight))
		container.addSubview(header)
		header.bind(model: model)
		header.layoutSubtreeIfNeeded()

		// Double-click on SpaceHeaderView must NOT enter inline rename (matching Original Arc;
		// rename is entered via Space options menu / Rename Space command).
		header.setHoveredForTesting(true)
		let midPoint = NSPoint(x: header.pillView.bounds.midX, y: header.pillView.bounds.midY)
		precondition(!header.handleHeaderClick(atPointInPill: midPoint, clickCount: 2))
		precondition(!header.isRenaming,
		             "double-click on SpaceHeaderView must never enter inline rename")

		// Menu-triggered rename enters borderless inline rename with Done button and hides hover pill.
		header.beginRenameForActiveSpace()
		precondition(header.isRenaming && !header.inlineRenameField.isHidden && !header.doneButton.isHidden,
		             "beginRenameForActiveSpace must start borderless inline rename with Done button")
		precondition(header.ellipsisButton.isHidden && !header.isPillHoverFillVisible,
		             "inline rename must hide trailing ellipsis and hover pill fill")
		precondition(!header.inlineRenameField.isBordered
			&& !header.inlineRenameField.drawsBackground
			&& header.inlineRenameField.focusRingType == .none,
			"SpaceHeaderView inline rename field must remain borderless with zero focus ring")

		// Simulate active CJK IME marked text: Return and Escape must pass through untouched!
		let editor = header.inlineRenameField.currentEditor() as! NSTextView
		editor.setMarkedText("zhongwen", selectedRange: NSRange(location: 8, length: 0), replacementRange: NSRange(location: 0, length: editor.string.count))
		precondition(editor.hasMarkedText() && IMECompositionGuard.hasActiveMarkedText(in: header.inlineRenameField))

		let enterBlocked = header.control(
			header.inlineRenameField,
			textView: editor,
			doCommandBy: #selector(NSResponder.insertNewline(_:))
		)
		let escapeBlocked = header.control(
			header.inlineRenameField,
			textView: editor,
			doCommandBy: #selector(NSResponder.cancelOperation(_:))
		)
		precondition(!enterBlocked && !escapeBlocked && header.isRenaming && spy.renamedSpaces.isEmpty,
		             "CJK IME marked text must guard Return and Escape from prematurely committing or cancelling rename")

		// Unmark IME text and press Return -> commits trimmed name once.
		editor.unmarkText()
		header.inlineRenameField.stringValue = "  Research Lab  "
		let enterCommitted = header.control(
			header.inlineRenameField,
			textView: editor,
			doCommandBy: #selector(NSResponder.insertNewline(_:))
		)
		precondition(enterCommitted && !header.isRenaming, "Return after IME unmark must commit inline rename")
		precondition(spy.renamedSpaces.count == 1 && spy.renamedSpaces[0].0 == space.id && spy.renamedSpaces[0].1 == "Research Lab",
		             "inline rename must commit trimmed Space name once")

		// Start rename again and press Escape -> cancels cleanly without emitting another rename.
		header.beginRenameForActiveSpace()
		precondition(header.isRenaming)
		header.inlineRenameField.stringValue = "Discarded"
		if let escEditor = header.inlineRenameField.currentEditor() as? NSTextView {
			let cancelled = header.control(
				header.inlineRenameField,
				textView: escEditor,
				doCommandBy: #selector(NSResponder.cancelOperation(_:))
			)
			precondition(cancelled)
		} else {
			header.cancelInlineRename()
		}
		precondition(!header.isRenaming && spy.renamedSpaces.count == 1,
		             "Escape must cancel inline rename without renaming Space")
	}
}
