import AppKit

/// Builds the native macOS Dock menu in original macOS Arc style (zero Chromium
/// profile / "Your Chromium" / "Person N" items).
final class DockMenuBuilder: NSObject {
	struct Snapshot {
		let spaces: [SpaceRecord]
		let activeSpaceID: UUID?
	}

	private let snapshotProvider: () -> Snapshot
	private let onNewTab: () -> Void
	private let onNewWindow: () -> Void
	private let onSelectSpace: (UUID) -> Void

	init(
		snapshotProvider: @escaping () -> Snapshot,
		onNewTab: @escaping () -> Void,
		onNewWindow: @escaping () -> Void,
		onSelectSpace: @escaping (UUID) -> Void
	) {
		self.snapshotProvider = snapshotProvider
		self.onNewTab = onNewTab
		self.onNewWindow = onNewWindow
		self.onSelectSpace = onSelectSpace
		super.init()
	}

	func buildMenu() -> NSMenu {
		let menu = NSMenu(title: "RiArc")
		menu.autoenablesItems = false

		let newTabItem = NSMenuItem(
			title: "New Tab",
			action: #selector(handleNewTab(_:)),
			keyEquivalent: ""
		)
		newTabItem.target = self
		menu.addItem(newTabItem)

		let newWindowItem = NSMenuItem(
			title: "New Window",
			action: #selector(handleNewWindow(_:)),
			keyEquivalent: ""
		)
		newWindowItem.target = self
		menu.addItem(newWindowItem)

		let snapshot = snapshotProvider()
		let orderedSpaces = snapshot.spaces.sorted { lhs, rhs in
			if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
			return lhs.createdAt < rhs.createdAt
		}
		if !orderedSpaces.isEmpty {
			menu.addItem(NSMenuItem.separator())
			let header = NSMenuItem(title: "Spaces", action: nil, keyEquivalent: "")
			header.isEnabled = false
			menu.addItem(header)

			for space in orderedSpaces {
				let item = NSMenuItem(
					title: space.name,
					action: #selector(handleSelectSpace(_:)),
					keyEquivalent: ""
				)
				item.target = self
				item.representedObject = space.id
				item.state = (space.id == snapshot.activeSpaceID) ? .on : .off
				menu.addItem(item)
			}
		}

		return menu
	}

	@objc private func handleNewTab(_ sender: Any?) {
		onNewTab()
	}

	@objc private func handleNewWindow(_ sender: Any?) {
		onNewWindow()
	}

	@objc private func handleSelectSpace(_ sender: NSMenuItem) {
		guard let spaceID = sender.representedObject as? UUID else { return }
		onSelectSpace(spaceID)
	}
}
