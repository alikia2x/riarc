import AppKit
import ObjectiveC
import SwiftUI

struct SpaceCardDropDelegate: DropDelegate {
	let destination: SpaceCardDropPlanner.DropDestination
	@Binding var activeTabDrag: SpaceCardDropPlanner.DragPayload?
	@Binding var activeTabDropDestination: SpaceCardDropPlanner.DropDestination?
	let onPerformDrop: (SpaceCardDropPlanner.DropDestination) -> Bool

	func validateDrop(info: DropInfo) -> Bool {
		guard let payload = activeTabDrag else { return false }
		return SpaceCardDropPlanner.resolveMove(payload: payload, destination: destination) != nil
	}

	func dropEntered(info: DropInfo) {
		guard validateDrop(info: info) else { return }
		activeTabDropDestination = destination
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		guard validateDrop(info: info) else {
			if activeTabDropDestination == destination {
				activeTabDropDestination = nil
			}
			return DropProposal(operation: .forbidden)
		}
		activeTabDropDestination = destination
		return DropProposal(operation: .move)
	}

	func dropExited(info: DropInfo) {
		if activeTabDropDestination == destination {
			activeTabDropDestination = nil
		}
	}

	func performDrop(info: DropInfo) -> Bool {
		onPerformDrop(destination)
	}
}

struct SpaceCardCursorRectView: NSViewRepresentable {
	let isDragging: Bool

	func makeNSView(context: Context) -> CursorRectHostView {
		let view = CursorRectHostView()
		view.isDragging = isDragging
		return view
	}

	func updateNSView(_ nsView: CursorRectHostView, context: Context) {
		nsView.isDragging = isDragging
	}

	final class CursorRectHostView: NSView {
		var isDragging = false {
			didSet {
				if oldValue != isDragging {
					window?.invalidateCursorRects(for: self)
				}
			}
		}

		override func hitTest(_ point: NSPoint) -> NSView? {
			nil
		}

		override func resetCursorRects() {
			addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
		}
	}
}

struct SpaceCardProfilePillMenuButton: View {
	let profileName: String
	let currentProfileID: UUID
	let profiles: [ProfileRecord]
	let style: SpaceCardProfilePillStyle
	let onHoverChanged: (Bool) -> Void
	let onSelectProfile: (UUID) -> Void
	let onNewProfile: () -> Void

	@State private var anchorView: NSView?

	var body: some View {
		Button {
			presentProfileMenu()
		} label: {
			HStack(spacing: 3.5) {
				ArcProfileSmileyGlyph(
					size: 10.5,
					color: Color(nsColor: style.icon)
				)
				Text(profileName)
					.font(.system(size: SpaceCardAppearance.profilePillFontSize, weight: .medium))
					.foregroundColor(Color(nsColor: style.text))
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.padding(.horizontal, 6.5)
			.padding(.vertical, 2.5)
			.background(
				Capsule()
					.fill(Color(nsColor: style.fill))
			)
			.overlay(
				Capsule()
					.strokeBorder(Color(nsColor: style.border), lineWidth: 0.5)
			)
			.contentShape(Capsule())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.fixedSize(horizontal: true, vertical: false)
		.frame(maxWidth: 88)
		.background(SpaceCardMenuAnchorBridge { anchorView = $0 })
		.onHover { onHoverChanged($0) }
		.help("Profile: \(profileName)")
		.accessibilityLabel(Text("Profile: \(profileName)"))
	}

	private func presentProfileMenu() {
		guard let anchorView else { return }
		let menu = SpaceCardProfileMenuBuilder.buildMenu(
			profiles: profiles,
			currentProfileID: currentProfileID,
			onSelectProfile: onSelectProfile,
			onNewProfile: onNewProfile
		)
		menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: anchorView)
	}
}

private enum SpaceCardProfileMenuBuilder {
	private static var targetKey: UInt8 = 0

	static func buildMenu(
		profiles: [ProfileRecord],
		currentProfileID: UUID,
		onSelectProfile: @escaping (UUID) -> Void,
		onNewProfile: @escaping () -> Void
	) -> NSMenu {
		let menu = NSMenu(title: "Profile")
		menu.autoenablesItems = false
		let target = SpaceCardProfileMenuTarget(
			onSelectProfile: onSelectProfile,
			onNewProfile: onNewProfile
		)
		objc_setAssociatedObject(menu, &targetKey, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

		for profile in profiles {
			let item = NSMenuItem(
				title: profile.name,
				action: #selector(SpaceCardProfileMenuTarget.selectProfile(_:)),
				keyEquivalent: ""
			)
			item.target = target
			item.representedObject = profile.id
			item.state = profile.id == currentProfileID ? .on : .off
			item.isEnabled = true
			menu.addItem(item)
		}

		menu.addItem(.separator())

		let newProfileItem = NSMenuItem(
			title: "New Profile…",
			action: #selector(SpaceCardProfileMenuTarget.createNewProfile(_:)),
			keyEquivalent: ""
		)
		newProfileItem.target = target
		newProfileItem.isEnabled = true
		menu.addItem(newProfileItem)

		return menu
	}
}

private final class SpaceCardProfileMenuTarget: NSObject {
	private let onSelectProfile: (UUID) -> Void
	private let onNewProfile: () -> Void

	init(
		onSelectProfile: @escaping (UUID) -> Void,
		onNewProfile: @escaping () -> Void
	) {
		self.onSelectProfile = onSelectProfile
		self.onNewProfile = onNewProfile
	}

	@objc func selectProfile(_ sender: NSMenuItem) {
		guard let profileID = sender.representedObject as? UUID else { return }
		onSelectProfile(profileID)
	}

	@objc func createNewProfile(_ sender: NSMenuItem) {
		onNewProfile()
	}
}

private final class SpaceCardMenuAnchorNSView: NSView {
	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}
}

private struct SpaceCardMenuAnchorBridge: NSViewRepresentable {
	let onResolve: (NSView) -> Void

	func makeNSView(context: Context) -> SpaceCardMenuAnchorNSView {
		let view = SpaceCardMenuAnchorNSView(frame: .zero)
		DispatchQueue.main.async { onResolve(view) }
		return view
	}

	func updateNSView(_ nsView: SpaceCardMenuAnchorNSView, context: Context) {
		DispatchQueue.main.async { onResolve(nsView) }
	}
}
