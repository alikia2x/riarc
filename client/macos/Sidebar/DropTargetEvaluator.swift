import CoreGraphics
import Foundation

// MARK: - Immutable Drag Payload

/// Immutable identity and origin metadata captured at drag start.
///
/// Carried through Space Bar spring-load and empty-Favorites re-snapshots so
/// cross-space and cross-profile validation always knows the original item identity.
struct DragPayload: Equatable, Hashable, Sendable {
	let itemID: UUID
	let itemKind: SidebarItemKind
	let sourceProfileID: UUID
	let sourceSpaceID: UUID?
	let sourceSection: SidebarSection
	let sourceSplitGroupID: UUID?
	let descendantIDs: Set<UUID>

	init(
		itemID: UUID,
		itemKind: SidebarItemKind,
		sourceProfileID: UUID,
		sourceSpaceID: UUID?,
		sourceSection: SidebarSection,
		sourceSplitGroupID: UUID? = nil,
		descendantIDs: Set<UUID> = []
	) {
		self.itemID = itemID
		self.itemKind = itemKind
		self.sourceProfileID = sourceProfileID
		self.sourceSpaceID = sourceSpaceID
		self.sourceSection = sourceSection
		self.sourceSplitGroupID = sourceSplitGroupID
		self.descendantIDs = descendantIDs
	}

	func containsOrIsDescendant(_ candidateID: UUID) -> Bool {
		candidateID == itemID || descendantIDs.contains(candidateID)
	}
}

// MARK: - Snapshot Revalidation & Hysteresis Timing

/// Explicit events that invalidate and re-capture `RestingGeometrySnapshot` during an active drag.
enum SnapshotRevalidationTrigger: Equatable, Hashable, Sendable {
	case emptyFavoritesReveal
	case folderSpringLoad(folderID: UUID)
	case spaceBarSpringLoad(spaceID: UUID)

	static let folderSpringLoadDelay: TimeInterval = 0.35
	static let spaceBarSpringLoadDelay: TimeInterval = 0.35
	static let hysteresisLockDuration: TimeInterval = 0.12
}

/// Pure value-type tracker for post-resnapshot hysteresis lock windows.
struct SnapshotHysteresisGate: Equatable, Sendable {
	private(set) var lastTrigger: SnapshotRevalidationTrigger?
	private(set) var lockedUntil: TimeInterval?

	init(lastTrigger: SnapshotRevalidationTrigger? = nil, lockedUntil: TimeInterval? = nil) {
		self.lastTrigger = lastTrigger
		self.lockedUntil = lockedUntil
	}

	mutating func recordResnapshot(
		trigger: SnapshotRevalidationTrigger,
		at now: TimeInterval,
		lockDuration: TimeInterval = SnapshotRevalidationTrigger.hysteresisLockDuration
	) {
		lastTrigger = trigger
		lockedUntil = now + max(0, lockDuration)
	}

	func isLockActive(at now: TimeInterval) -> Bool {
		guard let lockedUntil else { return false }
		return now < lockedUntil
	}

	mutating func clear() {
		lastTrigger = nil
		lockedUntil = nil
	}
}

// MARK: - Document-Space Resting Geometry Snapshot

/// Geometry snapshot of resting drop regions in flipped top-down document coordinates
/// (and stage coordinates for `stagePaneRects`).
struct RestingGeometrySnapshot: Equatable, Sendable {
	struct FavoriteSlotGeometry: Equatable, Sendable {
		let itemID: UUID
		let rect: CGRect

		init(itemID: UUID, rect: CGRect) {
			self.itemID = itemID
			self.rect = rect
		}
	}

	struct TreeDocumentRowGeometry: Equatable, Sendable {
		let itemID: UUID
		let kind: SidebarItemKind
		let section: SidebarSection
		let parentFolderID: UUID?
		let depth: Int
		let isCollapsed: Bool
		let firstChildID: UUID?
		let splitGroupID: UUID?
		let splitMemberIDs: [UUID]
		let rect: CGRect

		init(
			itemID: UUID,
			kind: SidebarItemKind,
			section: SidebarSection,
			parentFolderID: UUID? = nil,
			depth: Int = 0,
			isCollapsed: Bool = true,
			firstChildID: UUID? = nil,
			splitGroupID: UUID? = nil,
			splitMemberIDs: [UUID] = [],
			rect: CGRect
		) {
			self.itemID = itemID
			self.kind = kind
			self.section = section
			self.parentFolderID = parentFolderID
			self.depth = depth
			self.isCollapsed = isCollapsed
			self.firstChildID = firstChildID
			self.splitGroupID = splitGroupID
			self.splitMemberIDs = splitMemberIDs
			self.rect = rect
		}

		var effectiveSplitPaneCount: Int {
			max(splitMemberIDs.count, splitGroupID != nil ? 2 : 1)
		}

		func containsItem(_ id: UUID) -> Bool {
			itemID == id || splitMemberIDs.contains(id)
		}
	}

	struct SpaceBarSlotGeometry: Equatable, Sendable {
		let spaceID: UUID
		let profileID: UUID
		let isActive: Bool
		let rect: CGRect

		init(spaceID: UUID, profileID: UUID, isActive: Bool, rect: CGRect) {
			self.spaceID = spaceID
			self.profileID = profileID
			self.isActive = isActive
			self.rect = rect
		}
	}

	struct StagePaneGeometry: Equatable, Sendable {
		let paneItemID: UUID
		let splitGroupID: UUID?
		let currentPaneCount: Int
		let rect: CGRect

		init(
			paneItemID: UUID,
			splitGroupID: UUID? = nil,
			currentPaneCount: Int = 1,
			rect: CGRect
		) {
			self.paneItemID = paneItemID
			self.splitGroupID = splitGroupID
			self.currentPaneCount = max(1, currentPaneCount)
			self.rect = rect
		}
	}

	let revision: UInt64
	let activeProfileID: UUID
	let activeSpaceID: UUID?
	let lastResnapshotTrigger: SnapshotRevalidationTrigger?
	let favoritesRects: [FavoriteSlotGeometry]
	let emptyFavoritesZoneRect: CGRect?
	let spaceHeaderRect: CGRect?
	let treeDocumentRows: [TreeDocumentRowGeometry]
	let dividerRect: CGRect?
	let treeViewportRect: CGRect?
	let spaceBarSlots: [SpaceBarSlotGeometry]
	let stagePaneRects: [StagePaneGeometry]
	let maxSplitPaneCount: Int

	init(
		revision: UInt64 = 0,
		activeProfileID: UUID,
		activeSpaceID: UUID?,
		lastResnapshotTrigger: SnapshotRevalidationTrigger? = nil,
		favoritesRects: [FavoriteSlotGeometry] = [],
		emptyFavoritesZoneRect: CGRect? = nil,
		spaceHeaderRect: CGRect? = nil,
		treeDocumentRows: [TreeDocumentRowGeometry] = [],
		dividerRect: CGRect? = nil,
		treeViewportRect: CGRect? = nil,
		spaceBarSlots: [SpaceBarSlotGeometry] = [],
		stagePaneRects: [StagePaneGeometry] = [],
		maxSplitPaneCount: Int = DropTargetEvaluator.maxSplitPaneCount
	) {
		self.revision = revision
		self.activeProfileID = activeProfileID
		self.activeSpaceID = activeSpaceID
		self.lastResnapshotTrigger = lastResnapshotTrigger
		self.favoritesRects = favoritesRects
		self.emptyFavoritesZoneRect = emptyFavoritesZoneRect
		self.spaceHeaderRect = spaceHeaderRect
		self.treeDocumentRows = treeDocumentRows
		self.dividerRect = dividerRect
		self.treeViewportRect = treeViewportRect
		self.spaceBarSlots = spaceBarSlots
		self.stagePaneRects = stagePaneRects
		self.maxSplitPaneCount = max(2, maxSplitPaneCount)
	}

	/// Returns a new snapshot with incremented revision and recorded trigger metadata.
	func withResnapshot(
		trigger: SnapshotRevalidationTrigger,
		activeProfileID: UUID? = nil,
		activeSpaceID: UUID?? = nil,
		favoritesRects: [FavoriteSlotGeometry]? = nil,
		emptyFavoritesZoneRect: CGRect?? = nil,
		spaceHeaderRect: CGRect?? = nil,
		treeDocumentRows: [TreeDocumentRowGeometry]? = nil,
		dividerRect: CGRect?? = nil,
		treeViewportRect: CGRect?? = nil,
		spaceBarSlots: [SpaceBarSlotGeometry]? = nil,
		stagePaneRects: [StagePaneGeometry]? = nil
	) -> RestingGeometrySnapshot {
		RestingGeometrySnapshot(
			revision: revision &+ 1,
			activeProfileID: activeProfileID ?? self.activeProfileID,
			activeSpaceID: activeSpaceID ?? self.activeSpaceID,
			lastResnapshotTrigger: trigger,
			favoritesRects: favoritesRects ?? self.favoritesRects,
			emptyFavoritesZoneRect: emptyFavoritesZoneRect ?? self.emptyFavoritesZoneRect,
			spaceHeaderRect: spaceHeaderRect ?? self.spaceHeaderRect,
			treeDocumentRows: treeDocumentRows ?? self.treeDocumentRows,
			dividerRect: dividerRect ?? self.dividerRect,
			treeViewportRect: treeViewportRect ?? self.treeViewportRect,
			spaceBarSlots: spaceBarSlots ?? self.spaceBarSlots,
			stagePaneRects: stagePaneRects ?? self.stagePaneRects,
			maxSplitPaneCount: maxSplitPaneCount
		)
	}
}

// MARK: - Evaluated Drop Target

enum DropSplitEdge: String, Equatable, Hashable, Sendable {
	case leading
	case trailing
}

enum EvaluatedDropTarget: Equatable, Hashable, Sendable {
	case favoriteBefore(UUID)
	case favoriteAfter(UUID)
	case favoriteAppend(profileID: UUID)
	case spaceHeader
	case rowBefore(UUID)
	case rowAfter(UUID)
	case intoFolder(UUID)
	case rowSplit(targetID: UUID, edge: DropSplitEdge, slotIndex: Int)
	case sectionEnd(section: SidebarSection, parentFolderID: UUID?)
	case spaceIcon(spaceID: UUID, targetProfileID: UUID, isCrossProfile: Bool)
	case stageSplit(paneItemID: UUID, edge: DropSplitEdge)
}

// MARK: - Pure Deterministic Drop Target Evaluator

/// Pure Foundation + CoreGraphics evaluator mapping a pointer position, immutable
/// `DragPayload`, resting geometry snapshot, and previous target to a deterministic
/// `EvaluatedDropTarget`.
enum DropTargetEvaluator {
	static let siblingMidpointHysteresis: CGFloat = 4.0
	static let folderTopZoneFraction: CGFloat = 0.25
	static let folderBottomZoneFraction: CGFloat = 0.75
	static let rowSplitEdgeFraction: CGFloat = 0.22
	static let rowSplitVerticalMarginFraction: CGFloat = 0.30
	static let stageSplitEdgeFraction: CGFloat = 0.22
	static let maxSplitPaneCount: Int = 4

	static func evaluate(
		point: CGPoint,
		payload: DragPayload,
		snapshot: RestingGeometrySnapshot,
		previousTarget: EvaluatedDropTarget?,
		hysteresisLockActive: Bool
	) -> EvaluatedDropTarget? {
		if hysteresisLockActive,
		   let previousTarget,
		   isTargetValid(previousTarget, payload: payload, snapshot: snapshot) {
			return previousTarget
		}

		// 1. Space Bar icons (accepts tabs and folders, including cross-profile Spaces).
		if let spaceHit = snapshot.spaceBarSlots.first(where: { $0.rect.contains(point) }) {
			return evaluateSpaceBarSlot(spaceHit, payload: payload)
		}

		// 2. Favorites grid & revealed empty Favorites zone (tabs only, profile-scoped).
		if let favTarget = evaluateFavorites(
			point: point,
			payload: payload,
			snapshot: snapshot,
			previousTarget: previousTarget
		) {
			return favTarget.resolved
		}

		// 3. Space header full-bleed drop band (pins tabs or folders to top of Pinned).
		if let headerRect = snapshot.spaceHeaderRect, headerRect.contains(point) {
			guard snapshot.activeSpaceID != nil else { return nil }
			if payload.itemKind == .folder && payload.sourceSection != .pinned {
				return nil
			}
			return .spaceHeader
		}

		// 4. Section divider between Pinned and Today.
		if let dividerRect = snapshot.dividerRect, dividerRect.contains(point) {
			let upperHalf = point.y < dividerRect.midY
			if upperHalf {
				return .sectionEnd(section: .pinned, parentFolderID: nil)
			}
			guard payload.itemKind == .tab else { return nil }
			return .sectionEnd(section: .today, parentFolderID: nil)
		}

		// 5. Tree document rows (Pinned folders/tabs/splits & Today tabs/splits).
		if let rowIndex = resolveTreeRowIndex(at: point, rows: snapshot.treeDocumentRows) {
			return evaluateTreeRow(
				at: rowIndex,
				point: point,
				payload: payload,
				snapshot: snapshot,
				previousTarget: previousTarget
			)
		}

		// 6. Stage pane split drop zones (tabs only, 22% leading/trailing edges, < 4 panes).
		if let paneHit = snapshot.stagePaneRects.first(where: { $0.rect.contains(point) }) {
			return evaluateStagePane(paneHit, point: point, payload: payload, snapshot: snapshot)
		}

		// 7. Open space inside the tab list (empty Today section, below last row > 6pt, or empty Space).
		if let openAreaTarget = evaluateOpenTreeArea(point: point, payload: payload, snapshot: snapshot) {
			return openAreaTarget
		}

		return nil
	}

	static func isTargetValid(
		_ target: EvaluatedDropTarget,
		payload: DragPayload,
		snapshot: RestingGeometrySnapshot
	) -> Bool {
		switch target {
		case .favoriteBefore(let id), .favoriteAfter(let id):
			guard payload.itemKind == .tab, id != payload.itemID else { return false }
			return snapshot.favoritesRects.contains(where: { $0.itemID == id })

		case .favoriteAppend(let profileID):
			guard payload.itemKind == .tab else { return false }
			return snapshot.activeProfileID == profileID && snapshot.emptyFavoritesZoneRect != nil

		case .spaceHeader:
			guard snapshot.activeSpaceID != nil else { return false }
			return payload.itemKind == .tab || payload.sourceSection == .pinned

		case .rowBefore(let id), .rowAfter(let id):
			guard let row = snapshot.treeDocumentRows.first(where: { $0.itemID == id }) else {
				return false
			}
			return canTargetTreeRow(row, payload: payload)

		case .intoFolder(let folderID):
			guard let row = snapshot.treeDocumentRows.first(where: { $0.itemID == folderID }),
			      row.kind == .folder,
			      row.section == .pinned else {
				return false
			}
			return canTargetTreeRow(row, payload: payload)

		case .rowSplit(let targetID, _, let slotIndex):
			guard slotIndex >= 0,
			      let row = snapshot.treeDocumentRows.first(where: { $0.itemID == targetID }) else {
				return false
			}
			return canSplitTreeRow(row, payload: payload, maxPaneCount: snapshot.maxSplitPaneCount)

		case .sectionEnd(let section, let parentFolderID):
			if payload.itemKind == .folder {
				guard payload.sourceSection == .pinned, section == .pinned else { return false }
				if let parentFolderID {
					guard !payload.containsOrIsDescendant(parentFolderID),
					      let folder = snapshot.treeDocumentRows.first(where: { $0.itemID == parentFolderID }),
					      folder.kind == .folder,
					      folder.section == .pinned else {
						return false
					}
				}
				return true
			}
			if let parentFolderID {
				guard let folder = snapshot.treeDocumentRows.first(where: { $0.itemID == parentFolderID }),
				      folder.kind == .folder,
				      folder.section == section else {
					return false
				}
			}
			return true

		case .spaceIcon(let spaceID, let targetProfileID, let isCrossProfile):
			guard let slot = snapshot.spaceBarSlots.first(where: { $0.spaceID == spaceID }),
			      slot.profileID == targetProfileID,
			      isCrossProfile == (targetProfileID != payload.sourceProfileID) else {
				return false
			}
			return evaluateSpaceBarSlot(slot, payload: payload) != nil

		case .stageSplit(let paneItemID, _):
			guard let pane = snapshot.stagePaneRects.first(where: { $0.paneItemID == paneItemID }) else {
				return false
			}
			return canSplitStagePane(pane, payload: payload, maxPaneCount: snapshot.maxSplitPaneCount)
		}
	}

	// MARK: - Zone Evaluators

	private static func evaluateSpaceBarSlot(
		_ slot: RestingGeometrySnapshot.SpaceBarSlotGeometry,
		payload: DragPayload
	) -> EvaluatedDropTarget? {
		// Dropping a non-Favorite item onto the Space it already lives in is a no-op.
		if payload.sourceSection != .favorite && payload.sourceSpaceID == slot.spaceID {
			return nil
		}
		if payload.itemKind == .folder && payload.sourceSection != .pinned {
			return nil
		}
		return .spaceIcon(
			spaceID: slot.spaceID,
			targetProfileID: slot.profileID,
			isCrossProfile: slot.profileID != payload.sourceProfileID
		)
	}

	private struct FavoritesHitResult {
		let resolved: EvaluatedDropTarget?
	}

	private static func evaluateFavorites(
		point: CGPoint,
		payload: DragPayload,
		snapshot: RestingGeometrySnapshot,
		previousTarget: EvaluatedDropTarget?
	) -> FavoritesHitResult? {
		if let tileIndex = snapshot.favoritesRects.firstIndex(where: { $0.rect.contains(point) }) {
			// Folders are never permitted in Favorites.
			guard payload.itemKind == .tab else {
				return FavoritesHitResult(resolved: nil)
			}
			let tile = snapshot.favoritesRects[tileIndex]
			guard tile.itemID != payload.itemID else {
				return FavoritesHitResult(resolved: nil)
			}

			// Seam hysteresis across adjacent Favorite tiles in the same row.
			if tileIndex > 0 {
				let prev = snapshot.favoritesRects[tileIndex - 1]
				if previousTarget == .favoriteAfter(prev.itemID),
				   prev.itemID != payload.itemID,
				   abs(prev.rect.midY - tile.rect.midY) < tile.rect.height * 0.5,
				   point.x - tile.rect.minX <= siblingMidpointHysteresis {
					return FavoritesHitResult(resolved: .favoriteAfter(prev.itemID))
				}
			}
			if tileIndex + 1 < snapshot.favoritesRects.count {
				let next = snapshot.favoritesRects[tileIndex + 1]
				if previousTarget == .favoriteBefore(next.itemID),
				   next.itemID != payload.itemID,
				   abs(next.rect.midY - tile.rect.midY) < tile.rect.height * 0.5,
				   tile.rect.maxX - point.x <= siblingMidpointHysteresis {
					return FavoritesHitResult(resolved: .favoriteBefore(next.itemID))
				}
			}

			// Intra-tile 4pt midpoint hysteresis.
			let midX = tile.rect.midX
			if previousTarget == .favoriteBefore(tile.itemID),
			   point.x <= midX + siblingMidpointHysteresis {
				return FavoritesHitResult(resolved: .favoriteBefore(tile.itemID))
			}
			if previousTarget == .favoriteAfter(tile.itemID),
			   point.x >= midX - siblingMidpointHysteresis {
				return FavoritesHitResult(resolved: .favoriteAfter(tile.itemID))
			}

			return FavoritesHitResult(
				resolved: point.x < midX ? .favoriteBefore(tile.itemID) : .favoriteAfter(tile.itemID)
			)
		}

		if let emptyZone = snapshot.emptyFavoritesZoneRect, emptyZone.contains(point) {
			guard payload.itemKind == .tab else {
				return FavoritesHitResult(resolved: nil)
			}
			return FavoritesHitResult(resolved: .favoriteAppend(profileID: snapshot.activeProfileID))
		}

		return nil
	}

	private static func resolveTreeRowIndex(
		at point: CGPoint,
		rows: [RestingGeometrySnapshot.TreeDocumentRowGeometry]
	) -> Int? {
		if let direct = rows.firstIndex(where: { $0.rect.contains(point) }) {
			return direct
		}
		// Match narrow inter-row gaps (up to 6pt) inside the horizontal column of sibling rows.
		var bestIndex: Int?
		var bestDistance = CGFloat.greatestFiniteMagnitude
		for index in rows.indices {
			let rect = rows[index].rect
			guard point.x >= rect.minX && point.x <= rect.maxX else { continue }
			let dy: CGFloat
			if point.y < rect.minY {
				dy = rect.minY - point.y
			} else if point.y > rect.maxY {
				dy = point.y - rect.maxY
			} else {
				dy = 0
			}
			if dy <= 6.0 && dy < bestDistance {
				bestDistance = dy
				bestIndex = index
			}
		}
		return bestIndex
	}

	private static func evaluateTreeRow(
		at rowIndex: Int,
		point: CGPoint,
		payload: DragPayload,
		snapshot: RestingGeometrySnapshot,
		previousTarget: EvaluatedDropTarget?
	) -> EvaluatedDropTarget? {
		let rows = snapshot.treeDocumentRows
		let row = rows[rowIndex]
		guard canTargetTreeRow(row, payload: payload) else { return nil }

		let height = max(1, row.rect.height)
		let width = max(1, row.rect.width)
		let vFrac = (point.y - row.rect.minY) / height
		let hFrac = (point.x - row.rect.minX) / width

		// Folder row: 25% before / 50% into-folder / 25% after.
		if row.kind == .folder {
			if vFrac < folderTopZoneFraction {
				return .rowBefore(row.itemID)
			}
			if vFrac <= folderBottomZoneFraction {
				guard row.section == .pinned else { return nil }
				return .intoFolder(row.itemID)
			}
			if !row.isCollapsed, let firstChildID = row.firstChildID {
				guard !payload.containsOrIsDescendant(firstChildID) else { return nil }
				return .rowBefore(firstChildID)
			}
			return .rowAfter(row.itemID)
		}

		// Seam hysteresis between adjacent siblings runs before rowSplit so vertical dragging
		// across row seams never flickers into split-drop targets.
		if rowIndex > 0 {
			let prevRow = rows[rowIndex - 1]
			if previousTarget == .rowAfter(prevRow.itemID),
			   prevRow.section == row.section,
			   prevRow.parentFolderID == row.parentFolderID,
			   canTargetTreeRow(prevRow, payload: payload),
			   point.y - row.rect.minY <= siblingMidpointHysteresis {
				return .rowAfter(prevRow.itemID)
			}
		}
		if rowIndex + 1 < rows.count {
			let nextRow = rows[rowIndex + 1]
			if previousTarget == .rowBefore(nextRow.itemID),
			   nextRow.section == row.section,
			   nextRow.parentFolderID == row.parentFolderID,
			   canTargetTreeRow(nextRow, payload: payload),
			   row.rect.maxY - point.y <= siblingMidpointHysteresis {
				return .rowBefore(nextRow.itemID)
			}
		}

		// Tab / Split row: 22% leading/trailing horizontal split zone inside middle 40% vertical band
		// (tabs only, never folders, < 4 panes).
		let inVerticalSplitBand = vFrac >= rowSplitVerticalMarginFraction
			&& vFrac <= (1.0 - rowSplitVerticalMarginFraction)
		if inVerticalSplitBand && canSplitTreeRow(row, payload: payload, maxPaneCount: snapshot.maxSplitPaneCount) {
			if hFrac <= rowSplitEdgeFraction {
				return .rowSplit(targetID: row.itemID, edge: .leading, slotIndex: 0)
			}
			if hFrac >= (1.0 - rowSplitEdgeFraction) {
				return .rowSplit(
					targetID: row.itemID,
					edge: .trailing,
					slotIndex: row.effectiveSplitPaneCount
				)
			}
			// Existing multi-pane split row (2 or 3 panes): middle region targets interior split slot.
			if row.splitMemberIDs.count >= 2 {
				let slotCount = row.splitMemberIDs.count + 1
				let slotIndex = max(1, min(row.splitMemberIDs.count - 1, Int(floor(hFrac * CGFloat(slotCount)))))
				let edge: DropSplitEdge = hFrac < 0.5 ? .leading : .trailing
				return .rowSplit(targetID: row.itemID, edge: edge, slotIndex: slotIndex)
			}
		}

		// Intra-row 4pt midpoint hysteresis between `.rowBefore` and `.rowAfter`.
		let midY = row.rect.midY
		if previousTarget == .rowBefore(row.itemID),
		   point.y <= midY + siblingMidpointHysteresis {
			return .rowBefore(row.itemID)
		}
		if previousTarget == .rowAfter(row.itemID),
		   point.y >= midY - siblingMidpointHysteresis {
			return .rowAfter(row.itemID)
		}

		return point.y < midY ? .rowBefore(row.itemID) : .rowAfter(row.itemID)
	}

	private static func evaluateOpenTreeArea(
		point: CGPoint,
		payload: DragPayload,
		snapshot: RestingGeometrySnapshot
	) -> EvaluatedDropTarget? {
		let inExplicitViewport = snapshot.treeViewportRect?.contains(point) == true
		let inColumnFallback: Bool = {
			guard snapshot.treeViewportRect == nil else { return false }
			let columnRef = snapshot.dividerRect ?? snapshot.treeDocumentRows.last?.rect
			guard let col = columnRef, point.x >= col.minX && point.x <= col.maxX else {
				return false
			}
			if let dividerRect = snapshot.dividerRect {
				return point.y >= dividerRect.maxY
					|| (point.y < dividerRect.minY && (snapshot.spaceHeaderRect.map { point.y >= $0.maxY } ?? true))
			}
			if let lastRow = snapshot.treeDocumentRows.last {
				return point.y > lastRow.rect.maxY
			}
			return false
		}()
		guard inExplicitViewport || inColumnFallback else { return nil }

		if let dividerRect = snapshot.dividerRect {
			if point.y < dividerRect.minY {
				if payload.itemKind == .folder && payload.sourceSection != .pinned {
					return nil
				}
				return .sectionEnd(section: .pinned, parentFolderID: nil)
			}
			if point.y >= dividerRect.maxY {
				guard payload.itemKind == .tab else { return nil }
				if let firstToday = snapshot.treeDocumentRows.first(where: { $0.section == .today }),
				   point.y < firstToday.rect.minY,
				   canTargetTreeRow(firstToday, payload: payload) {
					return .rowBefore(firstToday.itemID)
				}
				return .sectionEnd(section: .today, parentFolderID: nil)
			}
		}

		if payload.itemKind == .tab {
			return .sectionEnd(section: .today, parentFolderID: nil)
		}
		if payload.itemKind == .folder,
		   payload.sourceSection == .pinned,
		   snapshot.treeDocumentRows.allSatisfy({ $0.section == .pinned }) {
			return .sectionEnd(section: .pinned, parentFolderID: nil)
		}
		return nil
	}

	private static func evaluateStagePane(
		_ pane: RestingGeometrySnapshot.StagePaneGeometry,
		point: CGPoint,
		payload: DragPayload,
		snapshot: RestingGeometrySnapshot
	) -> EvaluatedDropTarget? {
		guard canSplitStagePane(pane, payload: payload, maxPaneCount: snapshot.maxSplitPaneCount) else {
			return nil
		}
		let hFrac = (point.x - pane.rect.minX) / max(1, pane.rect.width)
		if hFrac <= stageSplitEdgeFraction {
			return .stageSplit(paneItemID: pane.paneItemID, edge: .leading)
		}
		if hFrac >= (1.0 - stageSplitEdgeFraction) {
			return .stageSplit(paneItemID: pane.paneItemID, edge: .trailing)
		}
		return nil
	}

	// MARK: - Eligibility Guards

	private static func canTargetTreeRow(
		_ row: RestingGeometrySnapshot.TreeDocumentRowGeometry,
		payload: DragPayload
	) -> Bool {
		if row.containsItem(payload.itemID) {
			return false
		}
		if payload.itemKind == .folder {
			guard payload.sourceSection == .pinned, row.section == .pinned else {
				return false
			}
			if payload.containsOrIsDescendant(row.itemID) {
				return false
			}
			if let parentID = row.parentFolderID, payload.containsOrIsDescendant(parentID) {
				return false
			}
		}
		return true
	}

	private static func canSplitTreeRow(
		_ row: RestingGeometrySnapshot.TreeDocumentRowGeometry,
		payload: DragPayload,
		maxPaneCount: Int
	) -> Bool {
		guard payload.itemKind == .tab,
		      payload.sourceSection != .favorite,
		      row.kind == .tab,
		      row.section != .favorite,
		      !row.containsItem(payload.itemID),
		      row.effectiveSplitPaneCount < maxPaneCount else {
			return false
		}
		if let targetGroupID = row.splitGroupID, targetGroupID == payload.sourceSplitGroupID {
			return false
		}
		return true
	}

	private static func canSplitStagePane(
		_ pane: RestingGeometrySnapshot.StagePaneGeometry,
		payload: DragPayload,
		maxPaneCount: Int
	) -> Bool {
		guard payload.itemKind == .tab,
		      payload.sourceSection != .favorite,
		      pane.paneItemID != payload.itemID,
		      pane.currentPaneCount < maxPaneCount else {
			return false
		}
		if let paneGroupID = pane.splitGroupID, paneGroupID == payload.sourceSplitGroupID {
			return false
		}
		return true
	}
}
