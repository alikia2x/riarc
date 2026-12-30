import AppKit
import SwiftUI

/// Full-width History browser window for deep exploration of multi-year history.
final class StageFullHistoryWindowController: NSObject, NSWindowDelegate {
	static let shared = StageFullHistoryWindowController()

	private(set) var window: NSWindow?
	private var visibilityToken: UUID?
	private weak var activeHistoryModel: SidebarHistoryViewModel?

	var isPresented: Bool {
		window != nil
	}

	var isWindowVisibleOnDesktop: Bool {
		window?.isVisible == true
	}

	func present(
		sidebarModel: SidebarViewModel,
		historyModel: SidebarHistoryViewModel,
		filterState: HistoryBrowserFilterState,
		relativeTo anchorWindow: NSWindow? = nil
	) {
		releaseVisibilityTokenIfNeeded()

		let rootView = StageFullHistoryView(
			sidebarModel: sidebarModel,
			historyModel: historyModel,
			filterState: filterState,
			onClose: { [weak self] in
				self?.close()
			}
		)

		let hostingController = NSHostingController(rootView: rootView)
		if #available(macOS 13.0, *) {
			hostingController.sizingOptions = []
			hostingController.safeAreaRegions = []
		}

		let targetWindow: NSWindow
		if let existing = window {
			existing.contentViewController = hostingController
			targetWindow = existing
		} else {
			let initialSize = NSSize(width: 960, height: 660)
			let created = NSWindow(
				contentRect: NSRect(origin: .zero, size: initialSize),
				styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
				backing: .buffered,
				defer: false
			)
			created.title = "History"
			created.titleVisibility = .hidden
			created.titlebarAppearsTransparent = true
			created.minSize = NSSize(width: 720, height: 480)
			created.isReleasedWhenClosed = false
			created.delegate = self
			created.contentViewController = hostingController
			created.setContentSize(initialSize)
			position(created, relativeTo: anchorWindow)
			window = created
			targetWindow = created
		}

		activeHistoryModel = historyModel
		visibilityToken = historyModel.acquireVisibilityToken()

		if NSApp?.activationPolicy() != .prohibited {
			targetWindow.makeKeyAndOrderFront(nil)
		}
	}

	func close() {
		releaseVisibilityTokenIfNeeded()
		if let current = window {
			window = nil
			current.delegate = nil
			current.orderOut(nil)
			current.close()
		}
	}

	func resetForTesting() {
		close()
	}

	func windowWillClose(_ notification: Notification) {
		releaseVisibilityTokenIfNeeded()
		if let closing = notification.object as? NSWindow, closing === window {
			window = nil
		}
	}

	private func releaseVisibilityTokenIfNeeded() {
		if let token = visibilityToken {
			visibilityToken = nil
			activeHistoryModel?.releaseVisibilityToken(token)
		}
		activeHistoryModel = nil
	}

	private func position(_ targetWindow: NSWindow, relativeTo anchorWindow: NSWindow?) {
		if let anchorWindow {
			let anchorFrame = anchorWindow.frame
			let size = targetWindow.frame.size
			let originX = anchorFrame.midX - size.width / 2
			let originY = anchorFrame.midY - size.height / 2
			targetWindow.setFrameOrigin(NSPoint(x: originX.rounded(), y: originY.rounded()))
		} else {
			targetWindow.center()
		}
	}
}
