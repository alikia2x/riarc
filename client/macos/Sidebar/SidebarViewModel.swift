import AppKit
import Combine
import UniformTypeIdentifiers

protocol SidebarActionDelegate: AnyObject {
	func sidebarPerform(_ command: BrowserCommand)
	func sidebarSelectTab(_ index: Int)
	func sidebarCloseTab(_ index: Int)
	func sidebarMoveTab(_ handle: ri_handle, before next: ri_handle?)
	func sidebarSelectItem(_ itemID: UUID)
	func sidebarCloseItem(_ itemID: UUID)
	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?)
}

extension SidebarActionDelegate {
	func sidebarSelectItem(_ itemID: UUID) {}
	func sidebarCloseItem(_ itemID: UUID) {}
	func sidebarMoveItem(_ itemID: UUID, before nextItemID: UUID?) {}
}

struct SidebarTabItem: Identifiable {
	let id: ri_handle
	let itemID: UUID
	var title: String
	var favicon: NSImage?
	var section: SidebarSection = .today
	var isLive: Bool = true
	var isAwayFromAnchor: Bool = false

	var stableID: UUID { itemID }

	init(
		id: ri_handle,
		itemID: UUID = UUID(),
		title: String,
		favicon: NSImage? = nil,
		section: SidebarSection = .today,
		isLive: Bool = true,
		isAwayFromAnchor: Bool = false
	) {
		self.id = id
		self.itemID = itemID
		self.title = title
		self.favicon = favicon
		self.section = section
		self.isLive = isLive
		self.isAwayFromAnchor = isAwayFromAnchor
	}
}

struct SidebarSnapshot {
	var items: [SidebarTabItem] = []
	var activeHandle: ri_handle?
	var activeItemID: UUID?
	var activeSpace: SpaceRecord?
	var activeProfile: ProfileRecord?
	var spaces: [SpaceRecord] = []
	var profiles: [ProfileRecord] = []
	var workspaceItems: [SidebarItemRecord] = []
	var locationURL = ""
	var locationFavicon: NSImage?
	var canGoBack = false
	var canGoForward = false
	var isLoading = false
	var animated = true
}

enum SidebarDropTarget: Equatable {
	case before(UUID)
	case end
}

final class SidebarViewModel: ObservableObject {
	static let dragType = UTType(exportedAs: "org.riarc.sidebar-tab", conformingTo: .data)
	weak var delegate: SidebarActionDelegate?
	@Published private(set) var snapshot = SidebarSnapshot()
	@Published var dropTarget: SidebarDropTarget?
	private(set) var draggedItemID: UUID?
	private var dragToken: UUID?
	private var pendingDropToken: UUID?

	var items: [SidebarTabItem] { snapshot.items }
	var hasActiveDrag: Bool {
		guard let draggedItemID else { return false }
		return items.contains { $0.itemID == draggedItemID }
	}

	func update(_ snapshot: SidebarSnapshot) {
		self.snapshot = snapshot
		if let draggedItemID, !snapshot.items.contains(where: { $0.itemID == draggedItemID }) {
			finishDrag()
		}
		if case .before(let nextID)? = dropTarget, !snapshot.items.contains(where: { $0.itemID == nextID }) {
			dropTarget = nil
		}
	}

	func perform(_ command: BrowserCommand) {
		finishDrag()
		delegate?.sidebarPerform(command)
	}

	func selectTab(_ handle: ri_handle) {
		guard let index = items.firstIndex(where: { $0.id == handle }) else { return }
		finishDrag()
		delegate?.sidebarSelectTab(index)
	}

	func selectItem(_ item: SidebarTabItem) {
		if item.id != 0 {
			selectTab(item.id)
		} else {
			finishDrag()
			delegate?.sidebarSelectItem(item.itemID)
		}
	}

	func closeTab(_ handle: ri_handle) {
		guard let index = items.firstIndex(where: { $0.id == handle }) else { return }
		finishDrag()
		delegate?.sidebarCloseTab(index)
	}

	func closeItem(_ item: SidebarTabItem) {
		if item.id != 0 {
			closeTab(item.id)
		} else {
			finishDrag()
			delegate?.sidebarCloseItem(item.itemID)
		}
	}

	func beginDrag(_ itemID: UUID) -> NSItemProvider {
		let provider = NSItemProvider()
		guard items.contains(where: { $0.itemID == itemID }) else { return provider }
		let token = UUID()
		draggedItemID = itemID
		dragToken = token
		pendingDropToken = nil
		dropTarget = nil
		let data = Data(token.uuidString.utf8)
		provider.registerDataRepresentation(forTypeIdentifier: Self.dragType.identifier, visibility: .ownProcess) { completion in
			completion(data, nil)
			return nil
		}
		return provider
	}

	func target(relativeTo itemID: UUID?, lowerHalf: Bool) -> SidebarDropTarget? {
		guard hasActiveDrag else { return nil }
		guard let itemID else { return .end }
		let others = items.filter { $0.itemID != draggedItemID }
		guard let index = others.firstIndex(where: { $0.itemID == itemID }) else { return nil }
		if !lowerHalf { return .before(itemID) }
		return index + 1 < others.count ? .before(others[index + 1].itemID) : .end
	}

	func acceptDrop(providers: [NSItemProvider] = [], target: SidebarDropTarget?) -> Bool {
		guard let itemID = draggedItemID, let token = dragToken, let target else { return false }
		let matchingProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(Self.dragType.identifier) })
		if let provider = matchingProvider {
			pendingDropToken = token
			provider.loadDataRepresentation(forTypeIdentifier: Self.dragType.identifier) { [weak self] data, _ in
				DispatchQueue.main.async {
					guard let self else { return }
					defer { self.finishDrag() }
					guard self.dragToken == token, data == Data(token.uuidString.utf8),
					      self.items.contains(where: { $0.itemID == itemID }) else { return }
					self.applyMove(itemID: itemID, target: target)
				}
			}
			DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
				if self?.dragToken == token { self?.finishDrag() }
			}
		} else {
			defer { finishDrag() }
			guard items.contains(where: { $0.itemID == itemID }) else { return false }
			applyMove(itemID: itemID, target: target)
		}
		return true
	}

	private func applyMove(itemID: UUID, target: SidebarDropTarget) {
		switch target {
		case .before(let nextID):
			guard nextID != itemID, items.contains(where: { $0.itemID == nextID }) else { return }
			delegate?.sidebarMoveItem(itemID, before: nextID)
		case .end:
			delegate?.sidebarMoveItem(itemID, before: nil)
		}
	}

	func endDragSession(cancelled: Bool) {
		if cancelled {
			finishDrag()
		} else if pendingDropToken == nil {
			dropTarget = nil
			DispatchQueue.main.async { [weak self] in
				if self?.pendingDropToken == nil {
					self?.finishDrag()
				}
			}
		} else {
			dropTarget = nil
		}
	}

	func finishDrag() {
		draggedItemID = nil
		dragToken = nil
		pendingDropToken = nil
		dropTarget = nil
	}
}
