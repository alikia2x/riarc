import AppKit
import QuartzCore
import SwiftUI

extension FloatingThemePickerPanelBridge.Coordinator {
	func presentPanel(content: PanelContent, deferredBuilder: (() -> PanelContent)? = nil) {
		guard let anchorView, let parentWindow = anchorView.window else {
			pendingContentBuilder = deferredBuilder ?? { content }
			return
		}
		teardownExitingPanel()
		pendingContentBuilder = nil
		isAwaitingDismissalSync = false
		presentationGeneration &+= 1

		let hosting = NSHostingView(rootView: content)
		if #available(macOS 13.0, *) {
			hosting.sizingOptions = .preferredContentSize
		}
		hosting.wantsLayer = true
		hosting.layer?.backgroundColor = NSColor.clear.cgColor
		let panelSize = Self.resolvedPanelSize(for: hosting.fittingSize)

		let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorInScreen = parentWindow.convertToScreen(anchorInWindow)
		let sidebarView = findSidebarAncestor(from: anchorView)
		let sidebarInScreen = sidebarView.map { view in
			parentWindow.convertToScreen(view.convert(view.bounds, to: nil))
		}
		let visibleScreen = parentWindow.screen?.visibleFrame
			?? NSScreen.main?.visibleFrame
			?? CGRect(x: 0, y: 0, width: 1440, height: 900)

		let visualOrigin = FloatingThemePickerLayout.panelOrigin(
			anchorFrameInScreen: anchorInScreen,
			sidebarFrameInScreen: sidebarInScreen,
			windowFrameInScreen: parentWindow.frame,
			panelSize: panelSize,
			visibleScreenFrame: visibleScreen
		)
		let visualCardFrame = CGRect(origin: visualOrigin, size: panelSize)
		let pad = FloatingThemePickerMotion.panelPadding
		let paddedRect = CGRect(
			x: visualOrigin.x - pad,
			y: visualOrigin.y - pad,
			width: panelSize.width + pad * 2,
			height: panelSize.height + pad * 2
		)

		let stageView = FloatingThemePickerStageView(frame: CGRect(origin: .zero, size: paddedRect.size))
		let cardContainer = FloatingThemePickerCardContainerView(
			frame: CGRect(x: pad, y: pad, width: panelSize.width, height: panelSize.height)
		)
		hosting.frame = cardContainer.bounds
		hosting.autoresizingMask = [.width, .height]
		cardContainer.addSubview(hosting)
		stageView.cardView = cardContainer
		stageView.addSubview(cardContainer)

		let panel = FloatingThemePickerPanel(
			contentRect: paddedRect,
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		panel.isOpaque = false
		panel.backgroundColor = .clear
		panel.hasShadow = false
		panel.isMovable = false
		panel.isMovableByWindowBackground = false
		panel.animationBehavior = .none
		panel.level = .popUpMenu
		panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
		panel.acceptsMouseMovedEvents = true
		panel.shadowContainerView = cardContainer
		panel.contentView = stageView
		let panelOwnerID = ObjectIdentifier(panel)
		panel.onKeyStatusChanged = { [weak parentWindow] isKey in
			guard let parentWindow else { return }
			AnchoredPanelPresenter.registerOwnedPanelKeyState(
				ownerID: panelOwnerID,
				parentWindow: parentWindow,
				isKey: isKey
			)
		}
		panel.onDismissRequest = { [weak self] in
			self?.dismissPanel(updateBinding: true, animated: true)
		}

		let isFlipped = cardContainer.layer?.isGeometryFlipped ?? false
		let anchorPointInCard = FloatingThemePickerMotion.anchorPointInCard(
			anchorFrameInScreen: anchorInScreen,
			cardFrameInScreen: visualCardFrame,
			cardBounds: cardContainer.bounds,
			isGeometryFlipped: isFlipped
		)

		self.panel = panel
		self.cardContainer = cardContainer
		self.hostingView = hosting
		self.activeAnchorPointInCard = anchorPointInCard
		self.attachedParentWindow = parentWindow
		installMonitors()

		let shouldAnimate = NSApp.activationPolicy() != .prohibited
			&& ArcMotion.shouldAnimate(window: parentWindow, animated: true)

		AnchoredPanelPresenter.setExternalFloatingSidebarAutoHideLock(
			ownerID: panelOwnerID,
			parentWindow: parentWindow,
			locked: true
		)
		panel.alphaValue = 1.0
		parentWindow.addChildWindow(panel, ordered: .above)
		if NSApp.activationPolicy() != .prohibited {
			AnchoredPanelPresenter.registerOwnedPanelKeyState(
				ownerID: panelOwnerID,
				parentWindow: parentWindow,
				isKey: true
			)
			panel.makeKeyAndOrderFront(nil)
			if !panel.isKeyWindow {
				AnchoredPanelPresenter.registerOwnedPanelKeyState(
					ownerID: panelOwnerID,
					parentWindow: parentWindow,
					isKey: false,
					restoreWebFocus: false
				)
			}
		}
		stageView.layoutSubtreeIfNeeded()

		if shouldAnimate, let cardLayer = cardContainer.layer {
			let startTransform = ArcMotion.anchoredTransform(
				bounds: cardLayer.bounds,
				currentAnchor: cardLayer.anchorPoint,
				anchorPointInLayer: anchorPointInCard,
				scale: FloatingThemePickerMotion.enterInitialScale,
				visualOffset: .zero,
				isGeometryFlipped: cardLayer.isGeometryFlipped
			)
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			cardLayer.removeAnimation(forKey: "themePickerTransform")
			cardLayer.removeAnimation(forKey: "themePickerOpacity")
			cardLayer.transform = CATransform3DIdentity
			cardLayer.opacity = 1.0

			let scaleAnim = ArcMotion.springAnimation(
				keyPath: "transform",
				spec: FloatingThemePickerMotion.enterSpring,
				fromValue: NSValue(caTransform3D: startTransform),
				toValue: NSValue(caTransform3D: CATransform3DIdentity)
			)
			let fadeAnim = ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: FloatingThemePickerMotion.enterFadeDuration,
				fromValue: NSNumber(value: 0.0),
				toValue: NSNumber(value: 1.0),
				timingFunction: CAMediaTimingFunction(name: .easeOut)
			)
			cardLayer.add(scaleAnim, forKey: "themePickerTransform")
			cardLayer.add(fadeAnim, forKey: "themePickerOpacity")
			CATransaction.commit()
		} else if let cardLayer = cardContainer.layer {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			cardLayer.removeAllAnimations()
			cardLayer.transform = CATransform3DIdentity
			cardLayer.opacity = 1.0
			CATransaction.commit()
		}
	}

	func dismissPanel(updateBinding: Bool, animated: Bool = true) {
		removeMonitors()
		pendingContentBuilder = nil
		presentationGeneration &+= 1
		let dismissalGeneration = presentationGeneration
		let needsBindingUpdate = updateBinding && isPresentedBinding.wrappedValue
		if needsBindingUpdate {
			isAwaitingDismissalSync = true
		} else {
			isAwaitingDismissalSync = false
		}
		let closingPanel = panel
		let closingCard = cardContainer
		let closingParent = attachedParentWindow
		let closingAnchor = activeAnchorPointInCard
		attachedParentWindow = nil
		cardContainer = nil
		hostingView = nil
		panel = nil

		if let closingPanel {
			closingPanel.onDismissRequest = nil
			closingPanel.onKeyStatusChanged = nil
			if let closingParent {
				let ownerID = ObjectIdentifier(closingPanel)
				AnchoredPanelPresenter.registerOwnedPanelKeyState(
					ownerID: ownerID,
					parentWindow: closingParent,
					isKey: false
				)
				AnchoredPanelPresenter.setExternalFloatingSidebarAutoHideLock(
					ownerID: ownerID,
					parentWindow: closingParent,
					locked: false
				)
			}
			let isHeadlessProhibited = NSApp.activationPolicy() == .prohibited
			let shouldAnimateExit = animated
				&& !isHeadlessProhibited
				&& ArcMotion.shouldAnimate(window: closingParent, animated: true)
				&& closingCard?.layer != nil
			if shouldAnimateExit, let cardLayer = closingCard?.layer {
				teardownExitingPanel()
				closingPanel.ignoresMouseEvents = true
				let currentTransform = cardLayer.presentation()?.transform ?? cardLayer.transform
				let currentOpacity = cardLayer.presentation()?.opacity ?? cardLayer.opacity
				let endTransform = ArcMotion.anchoredTransform(
					bounds: cardLayer.bounds,
					currentAnchor: cardLayer.anchorPoint,
					anchorPointInLayer: closingAnchor,
					scale: FloatingThemePickerMotion.exitTargetScale,
					visualOffset: .zero,
					isGeometryFlipped: cardLayer.isGeometryFlipped
				)

				CATransaction.begin()
				CATransaction.setDisableActions(true)
				cardLayer.removeAnimation(forKey: "themePickerTransform")
				cardLayer.removeAnimation(forKey: "themePickerOpacity")
				cardLayer.transform = endTransform
				cardLayer.opacity = 0.0

				let scaleAnim = ArcMotion.basicAnimation(
					keyPath: "transform",
					duration: FloatingThemePickerMotion.exitDuration,
					fromValue: NSValue(caTransform3D: currentTransform),
					toValue: NSValue(caTransform3D: endTransform),
					timingFunction: ArcMotion.dismissTimingFunction
				)
				let fadeAnim = ArcMotion.basicAnimation(
					keyPath: "opacity",
					duration: FloatingThemePickerMotion.exitDuration,
					fromValue: NSNumber(value: currentOpacity),
					toValue: NSNumber(value: 0.0),
					timingFunction: ArcMotion.dismissTimingFunction
				)
				cardLayer.add(scaleAnim, forKey: "themePickerTransform")
				cardLayer.add(fadeAnim, forKey: "themePickerOpacity")
				CATransaction.commit()

				exitingPanel = closingPanel
				exitingParentWindow = closingParent
				let timer = Timer(
					timeInterval: FloatingThemePickerMotion.exitDuration + 0.02,
					repeats: false
				) { [weak self] _ in
					self?.teardownExitingPanel()
				}
				exitDismissTimer = timer
				RunLoop.main.add(timer, forMode: .common)
			} else {
				closingParent?.removeChildWindow(closingPanel)
				closingPanel.orderOut(nil)
				closingPanel.contentView = nil
			}
		}
		if needsBindingUpdate {
			DispatchQueue.main.async { [weak self] in
				guard let self, self.presentationGeneration == dismissalGeneration else { return }
				self.isAwaitingDismissalSync = false
				if self.isPresentedBinding.wrappedValue {
					self.isPresentedBinding.wrappedValue = false
				}
			}
		}
	}
}
