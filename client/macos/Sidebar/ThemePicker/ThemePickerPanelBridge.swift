import AppKit
import SwiftUI

struct FloatingThemePickerPanelBridge<PanelContent: View>: NSViewRepresentable {
	@Binding var isPresented: Bool
	let panelContent: () -> PanelContent

	func makeCoordinator() -> Coordinator {
		Coordinator(isPresented: $isPresented)
	}

	func makeNSView(context: Context) -> FloatingThemePickerAnchorView {
		let anchor = FloatingThemePickerAnchorView(frame: .zero)
		context.coordinator.attachAnchor(anchor)
		return anchor
	}

	func updateNSView(_ nsView: FloatingThemePickerAnchorView, context: Context) {
		context.coordinator.attachAnchor(nsView)
		context.coordinator.isPresentedBinding = $isPresented
		context.coordinator.sync(isPresented: isPresented, content: panelContent)
	}

	static func dismantleNSView(_ nsView: FloatingThemePickerAnchorView, coordinator: Coordinator) {
		nsView.onWindowChanged = nil
		coordinator.dismissPanel(updateBinding: false, animated: false)
	}

	final class Coordinator {
		private static var minimumPanelHeight: CGFloat { 396 }

		var isPresentedBinding: Binding<Bool>
		weak var anchorView: FloatingThemePickerAnchorView?
		var panel: FloatingThemePickerPanel?
		var cardContainer: FloatingThemePickerCardContainerView?
		var hostingView: NSHostingView<PanelContent>?
		var activeAnchorPointInCard: CGPoint = .zero
		var exitingPanel: FloatingThemePickerPanel?
		weak var exitingParentWindow: NSWindow?
		var exitDismissTimer: Timer?
		private var localMouseMonitor: Any?
		private var resignObserver: NSObjectProtocol?
		weak var attachedParentWindow: NSWindow?
		var presentationGeneration: UInt64 = 0
		var isAwaitingDismissalSync = false
		var pendingContentBuilder: (() -> PanelContent)?

		init(isPresented: Binding<Bool>) {
			self.isPresentedBinding = isPresented
		}

		deinit {
			teardownExitingPanel()
			dismissPanel(updateBinding: false, animated: false)
		}

		static func resolvedPanelSize(for fittingSize: CGSize) -> CGSize {
			CGSize(
				width: max(SidebarThemePickerPopover.panelWidth, fittingSize.width),
				height: max(minimumPanelHeight, fittingSize.height)
			)
		}

		func attachAnchor(_ anchor: FloatingThemePickerAnchorView) {
			if anchorView !== anchor {
				anchorView?.onWindowChanged = nil
				anchorView = anchor
			}
			anchor.onWindowChanged = { [weak self] newWindow in
				self?.handleAnchorWindowChanged(newWindow)
			}
		}

		private func handleAnchorWindowChanged(_ newWindow: NSWindow?) {
			if newWindow == nil {
				pendingContentBuilder = nil
				teardownExitingPanel()
				if panel != nil {
					dismissPanel(updateBinding: false, animated: false)
				}
				return
			}
			if panel == nil,
			   !isAwaitingDismissalSync,
			   isPresentedBinding.wrappedValue,
			   let builder = pendingContentBuilder {
				pendingContentBuilder = nil
				presentPanel(content: builder())
			}
		}

		func sync(isPresented: Bool, content: @escaping () -> PanelContent) {
			if isPresented {
				if isAwaitingDismissalSync {
					return
				}
				if let hostingView, let panel, let cardContainer {
					hostingView.rootView = content()
					let targetSize = Self.resolvedPanelSize(for: hostingView.fittingSize)
					let pad = FloatingThemePickerMotion.panelPadding
					let paddedSize = CGSize(
						width: targetSize.width + pad * 2,
						height: targetSize.height + pad * 2
					)
					if panel.frame.size != paddedSize {
						var frame = panel.frame
						frame.size = paddedSize
						panel.setFrame(frame, display: true)
						cardContainer.frame = CGRect(x: pad, y: pad, width: targetSize.width, height: targetSize.height)
						hostingView.frame = cardContainer.bounds
					}
				} else {
					presentPanel(content: content(), deferredBuilder: content)
				}
			} else {
				isAwaitingDismissalSync = false
				pendingContentBuilder = nil
				presentationGeneration &+= 1
				if panel != nil {
					dismissPanel(updateBinding: false, animated: true)
				}
			}
		}

		func teardownExitingPanel() {
			exitDismissTimer?.invalidate()
			exitDismissTimer = nil
			if let stalePanel = exitingPanel {
				let staleParent = exitingParentWindow
				exitingPanel = nil
				exitingParentWindow = nil
				stalePanel.onKeyStatusChanged = nil
				if let staleParent {
					let ownerID = ObjectIdentifier(stalePanel)
					AnchoredPanelPresenter.registerOwnedPanelKeyState(
						ownerID: ownerID,
						parentWindow: staleParent,
						isKey: false,
						restoreWebFocus: false
					)
					AnchoredPanelPresenter.setExternalFloatingSidebarAutoHideLock(
						ownerID: ownerID,
						parentWindow: staleParent,
						locked: false
					)
				}
				staleParent?.removeChildWindow(stalePanel)
				stalePanel.orderOut(nil)
				stalePanel.contentView = nil
			}
		}

		func findSidebarAncestor(from view: NSView) -> NSView? {
			var cursor: NSView? = view
			while let current = cursor {
				if current is SidebarContainerView {
					return current
				}
				cursor = current.superview
			}
			return nil
		}

		func installMonitors() {
			removeMonitors()
			localMouseMonitor = NSEvent.addLocalMonitorForEvents(
				matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
			) { [weak self] event in
				guard let self, let panel = self.panel else { return event }
				if event.window !== panel {
					let clickedAnchor: Bool
					if event.type == .leftMouseDown,
					   !event.modifierFlags.contains(.control),
					   let anchor = self.anchorView,
					   anchor.window === event.window {
						let pt = anchor.convert(event.locationInWindow, from: nil)
						clickedAnchor = anchor.bounds.contains(pt)
					} else {
						clickedAnchor = false
					}
					self.dismissPanel(updateBinding: true, animated: true)
					return clickedAnchor ? nil : event
				} else if let cardContainer = self.cardContainer {
					let pointInCard = cardContainer.convert(event.locationInWindow, from: nil)
					if !cardContainer.bounds.contains(pointInCard) {
						self.dismissPanel(updateBinding: true, animated: true)
					}
				}
				return event
			}
			resignObserver = NotificationCenter.default.addObserver(
				forName: NSApplication.didResignActiveNotification,
				object: nil,
				queue: .main
			) { [weak self] _ in
				self?.dismissPanel(updateBinding: true, animated: true)
			}
		}

		func removeMonitors() {
			if let localMouseMonitor {
				NSEvent.removeMonitor(localMouseMonitor)
				self.localMouseMonitor = nil
			}
			if let resignObserver {
				NotificationCenter.default.removeObserver(resignObserver)
				self.resignObserver = nil
			}
		}
	}
}

extension View {
	func floatingThemePickerPanel<PanelContent: View>(
		isPresented: Binding<Bool>,
		@ViewBuilder content: @escaping () -> PanelContent
	) -> some View {
		background(
			FloatingThemePickerPanelBridge(
				isPresented: isPresented,
				panelContent: content
			)
		)
	}
}
