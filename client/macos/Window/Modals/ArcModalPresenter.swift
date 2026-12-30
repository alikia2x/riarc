import AppKit
import SwiftUI

enum ArcModalPresenter {
	static let didDismissNotification = Notification.Name("ArcModalPresenterDidDismiss")

	@discardableResult
	static func present<Content: View>(
		in window: NSWindow,
		id: ArcModalID,
		accessibilityIdentifier: String,
		focusOverlayImmediately: Bool = false,
		onConfirm: (() -> Void)? = nil,
		canConfirm: (() -> Bool)? = nil,
		onSecondaryAction: (() -> Void)? = nil,
		onCancel: (() -> Void)? = nil,
		content: (@escaping () -> Void) -> Content
	) -> ArcModalOverlayHostView? {
		guard let contentView = window.contentView else { return nil }
		let displacedOverlays: [ArcModalOverlayHostView] = contentView.subviews.compactMap { subview in
			guard let existing = subview as? ArcModalOverlayHostView, !existing.isDismissing else {
				return nil
			}
			return existing
		}
		let displacedCancels: [() -> Void] = displacedOverlays.compactMap(\.onDisplacedCancel)
		let displacedFocusLockIDs: [UUID] = displacedOverlays.map(\.focusLockID)

		weak var overlayRef: ArcModalOverlayHostView?
		var suppressingDismissNotification = false
		let notifyIfIdle: () -> Void = { [weak window] in
			guard let window, !isPresented(in: window) else { return }
			NotificationCenter.default.post(name: didDismissNotification, object: window)
		}
		let dismissOverlay: () -> Void = {
			guard let overlay = overlayRef, !overlay.isDismissing else { return }
			overlay.dismiss(animated: true)
			if !suppressingDismissNotification {
				notifyIfIdle()
			}
		}

		let handleCancel: () -> Void = {
			guard let overlay = overlayRef, !overlay.isDismissing else { return }
			suppressingDismissNotification = true
			dismissOverlay()
			suppressingDismissNotification = false
			onCancel?()
			notifyIfIdle()
		}

		let handleConfirm: (() -> Void)? = onConfirm.map { confirm in
			{
				guard let overlay = overlayRef, !overlay.isDismissing else { return }
				suppressingDismissNotification = true
				dismissOverlay()
				suppressingDismissNotification = false
				confirm()
				notifyIfIdle()
			}
		}

		let handleSecondary: (() -> Void)? = onSecondaryAction.map { secondary in
			{
				guard let overlay = overlayRef, !overlay.isDismissing else { return }
				suppressingDismissNotification = true
				dismissOverlay()
				suppressingDismissNotification = false
				secondary()
				notifyIfIdle()
			}
		}

		let activeTheme = (contentView as? ArcLayoutContainerView)?.activeTheme ?? .default
		let willAnimate = ArcMotion.shouldAnimate(window: window, animated: true)
		let overlay = ArcModalOverlayHostView(
			modalID: id,
			accessibilityIdentifier: accessibilityIdentifier,
			rootView: content(dismissOverlay),
			initiallyPresented: !willAnimate,
			theme: activeTheme,
			onEscape: handleCancel,
			onDisplacedCancel: onCancel,
			onConfirm: handleConfirm,
			canConfirm: canConfirm,
			onSecondaryAction: handleSecondary
		)
		overlayRef = overlay

		// Acquire focus lock for the incoming modal before displacing any previous modal so
		// modal replacement transitions 1 -> 2 -> 1 without premature web-focus restoration.
		if let layout = contentView as? ArcLayoutContainerView {
			layout.overlayController.acquireFocusLock(.modal(overlay.focusLockID))
		}
		dismiss(in: window, animated: false, notify: false)
		if let layout = contentView as? ArcLayoutContainerView {
			for displacedID in displacedFocusLockIDs {
				layout.overlayController.releaseFocusLock(.modal(displacedID), restoreWebFocusIfAppropriate: false)
			}
		}

		contentView.addSubview(overlay, positioned: .above, relativeTo: nil)
		NSLayoutConstraint.activate([
			overlay.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			overlay.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			overlay.topAnchor.constraint(equalTo: contentView.topAnchor),
			overlay.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
		])
		contentView.layoutSubtreeIfNeeded()
		overlay.beginPresentation(animated: willAnimate)
		if focusOverlayImmediately {
			window.makeFirstResponder(overlay)
		}
		for cancel in displacedCancels {
			cancel()
		}
		return overlay
	}

	static func dismiss(in window: NSWindow, animated: Bool = true, notify: Bool = true) {
		guard let contentView = window.contentView else { return }
		var dismissedAnyActive = false
		var dismissedFocusLockIDs: [UUID] = []
		for subview in Array(contentView.subviews) {
			if let overlay = subview as? ArcModalOverlayHostView {
				if !overlay.isDismissing {
					dismissedAnyActive = true
					dismissedFocusLockIDs.append(overlay.focusLockID)
				}
				overlay.dismiss(animated: animated)
			}
		}
		if notify && dismissedAnyActive && !isPresented(in: window) {
			NotificationCenter.default.post(name: didDismissNotification, object: window)
		} else if !notify, !dismissedFocusLockIDs.isEmpty, let layout = contentView as? ArcLayoutContainerView {
			for lockID in dismissedFocusLockIDs {
				layout.overlayController.releaseFocusLock(.modal(lockID), restoreWebFocusIfAppropriate: false)
			}
		}
	}

	static func activeOverlay(in window: NSWindow) -> ArcModalOverlayHostView? {
		guard let contentView = window.contentView else { return nil }
		return contentView.subviews.reversed().first(where: {
			guard let overlay = $0 as? ArcModalOverlayHostView else { return false }
			return !overlay.isDismissing
		}) as? ArcModalOverlayHostView
	}

	static func isPresented(in window: NSWindow) -> Bool {
		activeOverlay(in: window) != nil
	}

	static func activeModalID(in window: NSWindow) -> ArcModalID? {
		activeOverlay(in: window)?.modalID
	}

	@discardableResult
	static func cancelActiveModal(in window: NSWindow) -> Bool {
		guard let overlay = activeOverlay(in: window) else {
			return false
		}
		if let onEscape = overlay.onEscape {
			onEscape()
		} else {
			dismiss(in: window)
		}
		return true
	}

	@discardableResult
	static func confirmActiveModal(in window: NSWindow) -> Bool {
		guard let overlay = activeOverlay(in: window), let onConfirm = overlay.onConfirm else {
			return false
		}
		if overlay.canConfirm?() == false {
			return true
		}
		onConfirm()
		return true
	}

	@discardableResult
	static func triggerSecondaryActionOnActiveModal(in window: NSWindow) -> Bool {
		guard let overlay = activeOverlay(in: window), let onSecondary = overlay.onSecondaryAction else {
			return false
		}
		onSecondary()
		return true
	}
}
