import AppKit
import Foundation

final class ExtensionActionMenuReceiver: NSObject {
	private(set) var selectedCommandID: Int32?

	@objc func handleAction(_ sender: NSMenuItem) {
		selectedCommandID = Int32(sender.tag)
	}
}

enum ExtensionActionMenuBuilder {
	static func buildMenu(
		from snapshot: SDKExtensionActionMenuSnapshot,
		receiver: ExtensionActionMenuReceiver
	) -> NSMenu {
		let menu = NSMenu(title: "Extension Actions")
		menu.autoenablesItems = false
		populate(snapshot.items, into: menu, receiver: receiver)
		return menu
	}

	private static func populate(
		_ items: [SDKDynamicMenuItem],
		into menu: NSMenu,
		receiver: ExtensionActionMenuReceiver
	) {
		for entry in items {
			switch entry.type {
			case .separator:
				if menu.numberOfItems > 0 && menu.items.last?.isSeparatorItem == false {
					menu.addItem(NSMenuItem.separator())
				}
			case .submenu:
				let item = NSMenuItem(title: entry.label, action: nil, keyEquivalent: "")
				item.isEnabled = entry.enabled
				let submenu = NSMenu(title: entry.label)
				submenu.autoenablesItems = false
				populate(entry.children, into: submenu, receiver: receiver)
				item.submenu = submenu
				if let image = normalizedMenuIcon(from: entry.iconPNGData) {
					item.image = image
				}
				menu.addItem(item)
			case .command, .check, .radio:
				let item = NSMenuItem(
					title: entry.label,
					action: #selector(ExtensionActionMenuReceiver.handleAction(_:)),
					keyEquivalent: ""
				)
				item.target = receiver
				item.tag = Int(entry.commandID)
				item.isEnabled = entry.enabled
				if entry.type == .check || entry.type == .radio {
					item.state = entry.checked ? .on : .off
				}
				if let image = normalizedMenuIcon(from: entry.iconPNGData) {
					item.image = image
				}
				menu.addItem(item)
			}
		}
		while let last = menu.items.last, last.isSeparatorItem {
			menu.removeItem(last)
		}
	}

	static func normalizedMenuIcon(from pngData: Data) -> NSImage? {
		guard !pngData.isEmpty, let source = NSImage(data: pngData) else { return nil }
		let size = NSSize(width: 16, height: 16)
		let image = NSImage(size: size, flipped: false) { rect in
			NSGraphicsContext.current?.imageInterpolation = .high
			source.draw(in: rect)
			return true
		}
		image.isTemplate = false
		return image
	}
}
