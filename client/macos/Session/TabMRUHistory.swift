import AppKit
import Foundation
import ImageIO

struct TabSwitcherSplitPane: Equatable {
	let itemID: UUID
	let title: String
	let urlString: String
	let favicon: NSImage?
	let thumbnail: NSImage?
	let pageThemeColor: NSColor?

	static func == (lhs: TabSwitcherSplitPane, rhs: TabSwitcherSplitPane) -> Bool {
		lhs.itemID == rhs.itemID
			&& lhs.title == rhs.title
			&& lhs.urlString == rhs.urlString
			&& lhs.favicon === rhs.favicon
			&& lhs.thumbnail === rhs.thumbnail
			&& lhs.pageThemeColor == rhs.pageThemeColor
	}
}

struct TabSwitcherItem: Identifiable, Equatable {
	let id: UUID
	let title: String
	let urlString: String
	let favicon: NSImage?
	let thumbnail: NSImage?
	let pageThemeColor: NSColor?
	let isLive: Bool
	let isSleeping: Bool
	let splitGroupID: UUID?
	let splitOrientation: SplitOrientation?
	let splitPanes: [TabSwitcherSplitPane]

	var isSplit: Bool {
		splitGroupID != nil && splitPanes.count >= 2
	}

	static func == (lhs: TabSwitcherItem, rhs: TabSwitcherItem) -> Bool {
		lhs.id == rhs.id
			&& lhs.title == rhs.title
			&& lhs.urlString == rhs.urlString
			&& lhs.favicon === rhs.favicon
			&& lhs.thumbnail === rhs.thumbnail
			&& lhs.pageThemeColor == rhs.pageThemeColor
			&& lhs.isLive == rhs.isLive
			&& lhs.isSleeping == rhs.isSleeping
			&& lhs.splitGroupID == rhs.splitGroupID
			&& lhs.splitOrientation == rhs.splitOrientation
			&& lhs.splitPanes == rhs.splitPanes
	}
}

final class TabMRUHistory {
	private var orderedIDsBySpaceID: [UUID: [UUID]] = [:]

	func orderedIDs(for spaceID: UUID) -> [UUID] {
		orderedIDsBySpaceID[spaceID] ?? []
	}

	func recordActivation(_ itemID: UUID, in spaceID: UUID) {
		var ids = orderedIDsBySpaceID[spaceID] ?? []
		if ids.first == itemID {
			return
		}
		ids.removeAll { $0 == itemID }
		ids.insert(itemID, at: 0)
		orderedIDsBySpaceID[spaceID] = ids
	}

	func recordNavigation(_ itemID: UUID, in spaceID: UUID, isActive: Bool) {
		if isActive {
			recordActivation(itemID, in: spaceID)
		} else {
			var ids = orderedIDsBySpaceID[spaceID] ?? []
			if !ids.contains(itemID) {
				ids.append(itemID)
				orderedIDsBySpaceID[spaceID] = ids
			}
		}
	}

	func remove(_ itemID: UUID) {
		for spaceID in Array(orderedIDsBySpaceID.keys) {
			orderedIDsBySpaceID[spaceID]?.removeAll { $0 == itemID }
			if orderedIDsBySpaceID[spaceID]?.isEmpty == true {
				orderedIDsBySpaceID.removeValue(forKey: spaceID)
			}
		}
	}

	func remove(_ itemID: UUID, from spaceID: UUID) {
		orderedIDsBySpaceID[spaceID]?.removeAll { $0 == itemID }
		if orderedIDsBySpaceID[spaceID]?.isEmpty == true {
			orderedIDsBySpaceID.removeValue(forKey: spaceID)
		}
	}

	func removeSpace(_ spaceID: UUID) {
		orderedIDsBySpaceID.removeValue(forKey: spaceID)
	}

	func remove<S: Sequence>(contentsOf ids: S) where S.Element == UUID {
		let set = Set(ids)
		guard !set.isEmpty else { return }
		for spaceID in Array(orderedIDsBySpaceID.keys) {
			orderedIDsBySpaceID[spaceID]?.removeAll { set.contains($0) }
			if orderedIDsBySpaceID[spaceID]?.isEmpty == true {
				orderedIDsBySpaceID.removeValue(forKey: spaceID)
			}
		}
	}

	func removeAll() {
		orderedIDsBySpaceID.removeAll()
	}

	func resolveRecentTabs(
		in spaceID: UUID,
		availableTabs: [SidebarItemRecord],
		activeItemID: UUID?,
		liveTabIDs: Set<UUID>,
		maxCount: Int = TabSwitcherController.maxVisibleItems
	) -> [SidebarItemRecord] {
		guard maxCount > 0, !availableTabs.isEmpty else { return [] }
		let tabsByID = Dictionary(uniqueKeysWithValues: availableTabs.map { ($0.id, $0) })
		let sidebarIndexByID = Dictionary(uniqueKeysWithValues: availableTabs.enumerated().map { ($0.element.id, $0.offset) })

		var result: [SidebarItemRecord] = []
		var seenItemIDs: Set<UUID> = []
		var seenSplitGroupIDs: Set<UUID> = []

		func appendIfEligible(_ tab: SidebarItemRecord) {
			guard result.count < maxCount else { return }
			guard !seenItemIDs.contains(tab.id) else { return }
			if let groupID = tab.splitGroupID {
				guard seenSplitGroupIDs.insert(groupID).inserted else { return }
			}
			seenItemIDs.insert(tab.id)
			result.append(tab)
		}

		if let activeItemID, let activeTab = tabsByID[activeItemID] {
			appendIfEligible(activeTab)
		}

		for id in orderedIDs(for: spaceID) {
			guard result.count < maxCount else { break }
			if let tab = tabsByID[id] {
				appendIfEligible(tab)
			}
		}

		if result.count < maxCount {
			let remaining = availableTabs.filter { tab in
				guard !seenItemIDs.contains(tab.id) else { return false }
				if let groupID = tab.splitGroupID, seenSplitGroupIDs.contains(groupID) {
					return false
				}
				return true
			}
			let sortedBackfill = remaining.sorted { lhs, rhs in
				let lhsLive = liveTabIDs.contains(lhs.id)
				let rhsLive = liveTabIDs.contains(rhs.id)
				if lhsLive != rhsLive {
					return lhsLive && !rhsLive
				}
				let lhsDate = lhs.lastActiveAt ?? .distantPast
				let rhsDate = rhs.lastActiveAt ?? .distantPast
				if lhsDate != rhsDate {
					return lhsDate > rhsDate
				}
				return (sidebarIndexByID[lhs.id] ?? Int.max) < (sidebarIndexByID[rhs.id] ?? Int.max)
			}
			for tab in sortedBackfill {
				appendIfEligible(tab)
				if result.count >= maxCount {
					break
				}
			}
		}

		return result
	}
}

final class TabPreviewCache {
	static let defaultCapacity = 24
	static let thumbnailPixelSize = CGSize(width: 312, height: 208)

	struct Entry {
		let image: NSImage
		let url: String?
		let capturedAt: Date
	}

	private let capacity: Int
	private var entriesByID: [UUID: Entry] = [:]
	private var recencyOrder: [UUID] = []

	init(capacity: Int = TabPreviewCache.defaultCapacity) {
		self.capacity = max(1, capacity)
	}

	var count: Int { entriesByID.count }

	func image(for itemID: UUID) -> NSImage? {
		entriesByID[itemID]?.image
	}

	func entry(for itemID: UUID) -> Entry? {
		entriesByID[itemID]
	}

	func store(_ image: NSImage, for itemID: UUID, url: String? = nil, at date: Date = Date()) {
		entriesByID[itemID] = Entry(image: image, url: url, capturedAt: date)
		recencyOrder.removeAll { $0 == itemID }
		recencyOrder.insert(itemID, at: 0)
		while recencyOrder.count > capacity {
			let evicted = recencyOrder.removeLast()
			entriesByID.removeValue(forKey: evicted)
		}
	}

	func remove(_ itemID: UUID) {
		entriesByID.removeValue(forKey: itemID)
		recencyOrder.removeAll { $0 == itemID }
	}

	func remove<S: Sequence>(contentsOf ids: S) where S.Element == UUID {
		let set = Set(ids)
		guard !set.isEmpty else { return }
		for id in set {
			entriesByID.removeValue(forKey: id)
		}
		recencyOrder.removeAll { set.contains($0) }
	}

	func removeAll() {
		entriesByID.removeAll()
		recencyOrder.removeAll()
	}

	static func captureTargetPixelSize(
		forViewportSize viewportSize: CGSize,
		targetPixelSize: CGSize = thumbnailPixelSize
	) -> CGSize {
		let dstWidth = max(1, Int(targetPixelSize.width.rounded()))
		let dstHeight = max(1, Int(targetPixelSize.height.rounded()))
		guard viewportSize.width > 0, viewportSize.height > 0 else {
			return CGSize(width: dstWidth, height: dstHeight)
		}
		let targetAspect = CGFloat(dstWidth) / CGFloat(dstHeight)
		let srcAspect = viewportSize.width / viewportSize.height
		let maxDimension: CGFloat = 1024
		let idealWidth: CGFloat
		let idealHeight: CGFloat
		if srcAspect > targetAspect {
			idealWidth = max(CGFloat(dstWidth), CGFloat(dstHeight) * srcAspect)
			idealHeight = CGFloat(dstHeight)
		} else {
			idealWidth = CGFloat(dstWidth)
			idealHeight = max(CGFloat(dstHeight), CGFloat(dstWidth) / srcAspect)
		}
		let largest = max(idealWidth, idealHeight)
		if largest > maxDimension {
			let clampScale = maxDimension / largest
			return CGSize(
				width: max(1, (idealWidth * clampScale).rounded()),
				height: max(1, (idealHeight * clampScale).rounded())
			)
		}
		return CGSize(
			width: max(1, idealWidth.rounded()),
			height: max(1, idealHeight.rounded())
		)
	}

	static func makeThumbnailCGImage(
		fromPNGData pngData: Data,
		targetPixelSize: CGSize = thumbnailPixelSize
	) -> CGImage? {
		guard !pngData.isEmpty,
		      let imageSource = CGImageSourceCreateWithData(pngData as CFData, nil),
		      let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
			return nil
		}
		let srcWidth = CGFloat(cgImage.width)
		let srcHeight = CGFloat(cgImage.height)
		guard srcWidth > 0, srcHeight > 0 else { return nil }

		let dstWidth = max(1, Int(targetPixelSize.width.rounded()))
		let dstHeight = max(1, Int(targetPixelSize.height.rounded()))
		if cgImage.width == dstWidth && cgImage.height == dstHeight {
			return cgImage
		}
		let targetAspect = CGFloat(dstWidth) / CGFloat(dstHeight)
		let srcAspect = srcWidth / srcHeight

		// Top-anchored aspect-fill crop so web page headers stay visible at the top of the card.
		let cropRect: CGRect
		if srcAspect > targetAspect {
			let cropWidth = srcHeight * targetAspect
			let cropX = ((srcWidth - cropWidth) * 0.5).rounded()
			cropRect = CGRect(x: cropX, y: 0, width: cropWidth, height: srcHeight)
		} else {
			let cropHeight = min(srcHeight, srcWidth / targetAspect)
			cropRect = CGRect(x: 0, y: 0, width: srcWidth, height: cropHeight)
		}

		let cropped = cgImage.cropping(to: cropRect.integral) ?? cgImage

		guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
		      let context = CGContext(
			      data: nil,
			      width: dstWidth,
			      height: dstHeight,
			      bitsPerComponent: 8,
			      bytesPerRow: 0,
			      space: colorSpace,
			      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		      ) else {
			return cropped
		}
		context.interpolationQuality = .high
		context.draw(cropped, in: CGRect(x: 0, y: 0, width: dstWidth, height: dstHeight))
		return context.makeImage() ?? cropped
	}

	static func makeThumbnail(
		fromPNGData pngData: Data,
		targetPixelSize: CGSize = thumbnailPixelSize
	) -> NSImage? {
		guard let cgImage = makeThumbnailCGImage(fromPNGData: pngData, targetPixelSize: targetPixelSize) else {
			return nil
		}
		let dstWidth = max(1, Int(targetPixelSize.width.rounded()))
		let dstHeight = max(1, Int(targetPixelSize.height.rounded()))
		return NSImage(
			cgImage: cgImage,
			size: NSSize(width: CGFloat(dstWidth) * 0.5, height: CGFloat(dstHeight) * 0.5)
		)
	}
}

protocol TabSwitcherTimer: AnyObject {
	func invalidate()
}

final class MainRunLoopTabSwitcherTimer: TabSwitcherTimer {
	private var timer: Timer?

	init(delay: TimeInterval, handler: @escaping () -> Void) {
		let created = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
			handler()
		}
		RunLoop.main.add(created, forMode: .common)
		self.timer = created
	}

	func invalidate() {
		timer?.invalidate()
		timer = nil
	}
}

typealias TabSwitcherTimerScheduler = (TimeInterval, @escaping () -> Void) -> TabSwitcherTimer

final class TabSwitcherController {
	static let defaultRevealDelay: TimeInterval = 0.14
	static let maxVisibleItems = 5

	let revealDelay: TimeInterval
	private let scheduleTimer: TabSwitcherTimerScheduler
	private let isControlKeyPressed: () -> Bool

	private(set) var isActive = false
	private(set) var isHUDVisible = false
	private(set) var items: [TabSwitcherItem] = []
	private(set) var selectedIndex: Int = 0
	private(set) var initialActiveItemID: UUID?
	private(set) var didRevealHUDInLastSession = false

	private var revealTimer: TabSwitcherTimer?

	var onStateChanged: (() -> Void)?
	var onHUDRevealed: (() -> Void)?
	var onKeyboardSelectionChanged: (() -> Void)?
	var onCommit: ((UUID) -> Void)?
	var onCancel: (() -> Void)?

	init(
		revealDelay: TimeInterval = TabSwitcherController.defaultRevealDelay,
		scheduleTimer: @escaping TabSwitcherTimerScheduler = { delay, handler in
			MainRunLoopTabSwitcherTimer(delay: delay, handler: handler)
		},
		isControlKeyPressed: @escaping () -> Bool = {
			NSEvent.modifierFlags.contains(.control)
		}
	) {
		self.revealDelay = max(0, revealDelay)
		self.scheduleTimer = scheduleTimer
		self.isControlKeyPressed = isControlKeyPressed
	}

	deinit {
		revealTimer?.invalidate()
		revealTimer = nil
	}

	var selectedItem: TabSwitcherItem? {
		guard isActive, items.indices.contains(selectedIndex) else { return nil }
		return items[selectedIndex]
	}

	@discardableResult
	func handleTabPress(backward: Bool, makeItems: () -> [TabSwitcherItem]) -> Bool {
		if !isActive {
			let candidates = Array(makeItems().prefix(Self.maxVisibleItems))
			guard candidates.count > 1 else { return false }
			isActive = true
			isHUDVisible = false
			didRevealHUDInLastSession = false
			items = candidates
			initialActiveItemID = candidates[0].id
			selectedIndex = backward ? (candidates.count - 1) : 1

			if revealDelay <= 0 {
				isHUDVisible = true
				didRevealHUDInLastSession = true
			} else {
				revealTimer?.invalidate()
				revealTimer = scheduleTimer(revealDelay) { [weak self] in
					self?.revealHUDIfStillActive()
				}
			}
			onKeyboardSelectionChanged?()
			onStateChanged?()
			if isHUDVisible {
				onHUDRevealed?()
			}
			return true
		}

		guard !items.isEmpty else { return false }
		let delta = backward ? -1 : 1
		selectedIndex = ((selectedIndex + delta) % items.count + items.count) % items.count
		let didRevealNow = !isHUDVisible
		if !isHUDVisible {
			revealTimer?.invalidate()
			revealTimer = nil
			isHUDVisible = true
			didRevealHUDInLastSession = true
		}
		onKeyboardSelectionChanged?()
		onStateChanged?()
		if didRevealNow {
			onHUDRevealed?()
		}
		return true
	}

	@discardableResult
	func stepSelection(delta: Int) -> Bool {
		guard isActive, !items.isEmpty else { return false }
		selectedIndex = ((selectedIndex + delta) % items.count + items.count) % items.count
		let didRevealNow = !isHUDVisible
		if !isHUDVisible {
			revealTimer?.invalidate()
			revealTimer = nil
			isHUDVisible = true
			didRevealHUDInLastSession = true
		}
		onKeyboardSelectionChanged?()
		onStateChanged?()
		if didRevealNow {
			onHUDRevealed?()
		}
		return true
	}

	func hoverTile(at index: Int) {
		guard isActive, isHUDVisible, items.indices.contains(index), selectedIndex != index else { return }
		selectedIndex = index
		onStateChanged?()
	}

	@discardableResult
	func commitSelection(at overrideIndex: Int? = nil) -> UUID? {
		guard isActive else { return nil }
		revealTimer?.invalidate()
		revealTimer = nil
		let targetIndex = overrideIndex ?? selectedIndex
		let targetID = items.indices.contains(targetIndex) ? items[targetIndex].id : nil
		let revealed = isHUDVisible
		isActive = false
		isHUDVisible = false
		didRevealHUDInLastSession = revealed
		items = []
		selectedIndex = 0
		initialActiveItemID = nil
		onStateChanged?()
		if let targetID {
			onCommit?(targetID)
		}
		return targetID
	}

	func cancel() {
		guard isActive else { return }
		revealTimer?.invalidate()
		revealTimer = nil
		let revealed = isHUDVisible
		isActive = false
		isHUDVisible = false
		didRevealHUDInLastSession = revealed
		items = []
		selectedIndex = 0
		initialActiveItemID = nil
		onStateChanged?()
		onCancel?()
	}

	func updateThumbnail(_ image: NSImage, for itemID: UUID) {
		guard isActive else { return }
		var changed = false
		for idx in items.indices {
			let current = items[idx]
			if current.id == itemID || current.splitPanes.contains(where: { $0.itemID == itemID }) {
				let updatedPanes = current.splitPanes.map { pane -> TabSwitcherSplitPane in
					guard pane.itemID == itemID else { return pane }
					return TabSwitcherSplitPane(
						itemID: pane.itemID,
						title: pane.title,
						urlString: pane.urlString,
						favicon: pane.favicon,
						thumbnail: image,
						pageThemeColor: pane.pageThemeColor
					)
				}
				items[idx] = TabSwitcherItem(
					id: current.id,
					title: current.title,
					urlString: current.urlString,
					favicon: current.favicon,
					thumbnail: current.id == itemID ? image : current.thumbnail,
					pageThemeColor: current.pageThemeColor,
					isLive: current.isLive,
					isSleeping: current.isSleeping,
					splitGroupID: current.splitGroupID,
					splitOrientation: current.splitOrientation,
					splitPanes: updatedPanes
				)
				changed = true
			}
		}
		if changed && isHUDVisible {
			onStateChanged?()
		}
	}

	func updateFavicon(_ image: NSImage?, for itemID: UUID) {
		guard isActive else { return }
		var changed = false
		for idx in items.indices {
			let current = items[idx]
			if current.id == itemID || current.splitPanes.contains(where: { $0.itemID == itemID }) {
				let updatedPanes = current.splitPanes.map { pane -> TabSwitcherSplitPane in
					guard pane.itemID == itemID else { return pane }
					return TabSwitcherSplitPane(
						itemID: pane.itemID,
						title: pane.title,
						urlString: pane.urlString,
						favicon: image,
						thumbnail: pane.thumbnail,
						pageThemeColor: pane.pageThemeColor
					)
				}
				items[idx] = TabSwitcherItem(
					id: current.id,
					title: current.title,
					urlString: current.urlString,
					favicon: current.id == itemID ? image : current.favicon,
					thumbnail: current.thumbnail,
					pageThemeColor: current.pageThemeColor,
					isLive: current.isLive,
					isSleeping: current.isSleeping,
					splitGroupID: current.splitGroupID,
					splitOrientation: current.splitOrientation,
					splitPanes: updatedPanes
				)
				changed = true
			}
		}
		if changed && isHUDVisible {
			onStateChanged?()
		}
	}

	private func revealHUDIfStillActive() {
		revealTimer = nil
		guard isActive, !isHUDVisible else { return }
		guard isControlKeyPressed() else {
			_ = commitSelection()
			return
		}
		isHUDVisible = true
		didRevealHUDInLastSession = true
		onKeyboardSelectionChanged?()
		onStateChanged?()
		onHUDRevealed?()
	}
}
