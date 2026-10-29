import AppKit
import Combine
import UniformTypeIdentifiers

protocol SidebarActionDelegate: AnyObject {
	func sidebarAction(_ action: String)
	func sidebarSelectTab(_ index: Int)
	func sidebarCloseTab(_ index: Int)
	func sidebarMoveTab(_ handle: ri_handle, before next: ri_handle?)
}

struct SidebarTabItem: Identifiable {
	let id: ri_handle
	var title: String
	var favicon: NSImage?
}

struct SidebarSnapshot {
	var items: [SidebarTabItem] = []
	var activeHandle: ri_handle?
	var locationURL = ""
	var locationFavicon: NSImage?
	var canGoBack = false
	var canGoForward = false
	var isLoading = false
	var animated = true
}

enum SidebarDropTarget: Equatable {
	case before(ri_handle)
	case end
}

final class SidebarViewModel: ObservableObject {
	static let dragType = UTType(exportedAs: "org.riarc.sidebar-tab", conformingTo: .data)
	weak var delegate: SidebarActionDelegate?
	@Published private(set) var snapshot = SidebarSnapshot()
	@Published var dropTarget: SidebarDropTarget?
	private(set) var draggedHandle: ri_handle?
	private var dragToken: UUID?
	private var pendingDropToken: UUID?

	var items: [SidebarTabItem] { snapshot.items }
	var hasActiveDrag: Bool {
		guard let draggedHandle else { return false }
		return items.contains { $0.id == draggedHandle }
	}

	func update(_ snapshot: SidebarSnapshot) {
		self.snapshot = snapshot
		if let draggedHandle, !snapshot.items.contains(where: { $0.id == draggedHandle }) {
			finishDrag()
		}
		if case .before(let next)? = dropTarget, !snapshot.items.contains(where: { $0.id == next }) {
			dropTarget = nil
		}
	}

	func perform(_ action: String) {
		finishDrag()
		delegate?.sidebarAction(action)
	}

	func selectTab(_ handle: ri_handle) {
		guard let index = items.firstIndex(where: { $0.id == handle }) else { return }
		finishDrag()
		delegate?.sidebarSelectTab(index)
	}

	func closeTab(_ handle: ri_handle) {
		guard let index = items.firstIndex(where: { $0.id == handle }) else { return }
		finishDrag()
		delegate?.sidebarCloseTab(index)
	}

	func beginDrag(_ handle: ri_handle) -> NSItemProvider {
		let provider = NSItemProvider()
		guard items.contains(where: { $0.id == handle }) else { return provider }
		let token = UUID()
		draggedHandle = handle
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

	func target(relativeTo handle: ri_handle?, lowerHalf: Bool) -> SidebarDropTarget? {
		guard hasActiveDrag else { return nil }
		guard let handle else { return .end }
		let others = items.filter { $0.id != draggedHandle }
		guard let index = others.firstIndex(where: { $0.id == handle }) else { return nil }
		if !lowerHalf { return .before(handle) }
		return index + 1 < others.count ? .before(others[index + 1].id) : .end
	}

	func acceptDrop(providers: [NSItemProvider], target: SidebarDropTarget?) -> Bool {
		guard let handle = draggedHandle, let token = dragToken, let target,
		      let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(Self.dragType.identifier) }) else { return false }
		pendingDropToken = token
		provider.loadDataRepresentation(forTypeIdentifier: Self.dragType.identifier) { [weak self] data, _ in
			DispatchQueue.main.async {
				guard let self, self.dragToken == token else { return }
				defer { self.finishDrag() }
				guard data == Data(token.uuidString.utf8), self.items.contains(where: { $0.id == handle }) else { return }
				switch target {
				case .before(let next):
					guard next != handle, self.items.contains(where: { $0.id == next }) else { return }
					self.delegate?.sidebarMoveTab(handle, before: next)
				case .end:
					self.delegate?.sidebarMoveTab(handle, before: nil)
				}
			}
		}
		return true
	}

	func endDragSession(cancelled: Bool) {
		if cancelled || pendingDropToken == nil {
			finishDrag()
		} else {
			dropTarget = nil
		}
	}

	func finishDrag() {
		draggedHandle = nil
		dragToken = nil
		pendingDropToken = nil
		dropTarget = nil
	}
}
