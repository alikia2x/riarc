import AppKit
import QuartzCore
import SwiftUI

enum AppMotionAndToastTests {
	static func runAll() {
		testArcMotionCriticallyDampedSpringAndAnchorMath()
		testThemeAdaptiveFrostedToastPolarityAndAnimationState()
		testOverlayMotionAndReduceMotionContracts()
		testNavigationHistoryPreviewNonClippingPanelSizing()
	}

	private static func testArcMotionCriticallyDampedSpringAndAnchorMath() {
		defer { ArcMotion.reduceMotionOverride = nil }

		// 1. Every predefined spring preset must be critically damped (zeta >= 1.0, zero bounce).
		let presets: [(String, ArcSpringSpec)] = [
			("toastPopIn", ArcMotion.toastPopIn),
			("toastPulse", ArcMotion.toastPulse),
			("overlayPopIn", ArcMotion.overlayPopIn),
			("hudPopIn", ArcMotion.hudPopIn),
			("commandBarPopIn", ArcMotion.commandBarPopIn)
		]
		for (name, spec) in presets {
			precondition(
				abs(spec.dampingRatio - 1.0) < 0.001,
				"\(name) must be critically damped (zeta == 1.0), got \(spec.dampingRatio)"
			)
			let anim = ArcMotion.springAnimation(
				keyPath: "transform",
				spec: spec,
				fromValue: NSValue(caTransform3D: CATransform3DIdentity),
				toValue: NSValue(caTransform3D: CATransform3DIdentity)
			)
			precondition(anim.settlingDuration > 0.05 && anim.settlingDuration < 0.65,
			             "\(name) settlingDuration must be crisp and bounded, got \(anim.settlingDuration)")
		}

		// 2. Analytic critically damped step response is monotonic in [0, 1] with zero overshoot.
		precondition(ArcMotion.criticallyDampedProgress(at: 0.0) == 0.0)
		precondition(ArcMotion.criticallyDampedProgress(at: 1.0) == 1.0)
		var previous: CGFloat = 0.0
		for step in 1...40 {
			let t = CGFloat(step) / 40.0
			let value = ArcMotion.criticallyDampedProgress(at: t)
			precondition(value >= previous && value <= 1.0,
			             "critically damped curve must increase monotonically without overshoot at t=\(t), got \(value)")
			previous = value
		}

		// 3. Anchored transform around .topCenter keeps top-center fixed under scaling
		//    and maps negative visualOffset.height to visually upward (+Y in standard AppKit).
		let bounds = CGRect(x: 0, y: 0, width: 220, height: 46)
		let topCenterNonFlipped = ArcMotion.anchoredTransform(
			bounds: bounds,
			currentAnchor: .zero,
			visualAnchor: .topCenter,
			scale: 0.86,
			visualOffset: CGSize(width: 0, height: -10),
			isGeometryFlipped: false
		)
		let affine = CATransform3DGetAffineTransform(topCenterNonFlipped)
		let mappedTopCenter = CGPoint(x: 110, y: 46).applying(affine)
		precondition(abs(mappedTopCenter.x - 110) < 0.01,
		             "top-center X must stay horizontally centered, got \(mappedTopCenter.x)")
		precondition(abs(mappedTopCenter.y - 56) < 0.01,
		             "visualOffset.height = -10 in non-flipped AppKit must shift top-center up by +10pt, got \(mappedTopCenter.y)")

		let topCenterFlipped = ArcMotion.anchoredTransform(
			bounds: bounds,
			currentAnchor: .zero,
			visualAnchor: .topCenter,
			scale: 0.86,
			visualOffset: CGSize(width: 0, height: -10),
			isGeometryFlipped: true
		)
		let mappedFlipped = CGPoint(x: 110, y: 0).applying(CATransform3DGetAffineTransform(topCenterFlipped))
		precondition(abs(mappedFlipped.x - 110) < 0.01 && abs(mappedFlipped.y - (-10)) < 0.01,
		             "flipped top-center transform must shift up by -10pt, got \(mappedFlipped)")

		// 4. Reduce Motion disables AppKit and SwiftUI animations deterministically.
		ArcMotion.reduceMotionOverride = true
		precondition(ArcMotion.shouldReduceMotion)
		precondition(ArcMotion.swiftUISpring(reduceMotion: false) == nil)
		precondition(ArcMotion.swiftUIQuickSpring(reduceMotion: false) == nil)
		precondition(ArcMotion.swiftUIGlideSpring(reduceMotion: false) == nil)
		precondition(ArcMotion.swiftUIDismiss(reduceMotion: false) == nil)

		ArcMotion.reduceMotionOverride = false
		precondition(!ArcMotion.shouldReduceMotion)
		precondition(ArcMotion.swiftUISpring(reduceMotion: false) != nil)
		precondition(ArcMotion.swiftUISpring(reduceMotion: true) == nil)
		precondition(ArcMotion.swiftUIQuickSpring(reduceMotion: true) == nil)
		precondition(ArcMotion.swiftUIGlideSpring(reduceMotion: true) == nil)
		precondition(ArcMotion.swiftUIDismiss(reduceMotion: true) == nil)
		precondition(!ArcMotion.shouldAnimate(window: nil), "offscreen view without window must not animate")
	}

	private static func testThemeAdaptiveFrostedToastPolarityAndAnimationState() {
		defer { ArcMotion.reduceMotionOverride = nil }
		ArcMotion.reduceMotionOverride = true

		let layout = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1100, height: 720))
		layout.layoutSubtreeIfNeeded()

		// 1. Light Space theme resolves genuine frosted light glass pill + light beveled Share button.
		let lightSpaceTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.94, green: 0.93, blue: 0.91, alpha: 1.0)],
			appearance: "light"
		)
		layout.applyTheme(lightSpaceTheme, animated: false)
		let url1 = URL(string: "https://example.com/light")!
		layout.showToast("Copied Current URL", duration: 0, shareURL: url1)

		precondition(layout.isToastVisible)
		precondition(layout.toastAnimationPhase == .visible)
		precondition(!layout.isToastDarkStyle, "light Space theme must produce light frosted toast")
		precondition(layout.toastVisualEffectView.material == .hudWindow,
		             "toast must use NSVisualEffectView hudWindow frosted material")
		precondition(layout.toastVisualEffectView.blendingMode == .withinWindow,
		             "toast must blur withinWindow over web content")
		precondition(layout.toastVisualEffectView.state == .active)
		precondition(layout.toastVisualEffectView.appearance?.name == .aqua,
		             "light Space toast visual effect must lock to .aqua appearance")
		precondition(!layout.toastShareButton.usesDarkAppearance,
		             "light Space toast Share button must use light beveled styling")
		precondition(abs(layout.toastContainer.frame.height - 46) < 0.5,
		             "action toast height must match Arc reference (46pt), got \(layout.toastContainer.frame.height)")
		precondition(layout.toastShareButton.frame.size == NSSize(width: 34, height: 30),
		             "Share button must match Arc rounded keycap proportions (34x30)")
		precondition(!layout.toastIcon.isHidden,
		             "Copy-URL toast must display leading checkmark-shield icon alongside trailing Share button")
		precondition(layout.activeToastIconSymbolName == "checkmark.shield.fill",
		             "Copy-URL toast leading icon must be checkmark.shield.fill")
		precondition(layout.toastIcon.frame.maxX < layout.toastShareButton.frame.minX,
		             "leading checkmark-shield icon must sit to the left of trailing Share button")

		// 2. Switching to a Dark Space theme while the toast is visible dynamically flips polarity.
		let darkSpaceTheme = SpaceTheme(
			style: .solid,
			colors: [ThemeColorRGBA(red: 0.14, green: 0.14, blue: 0.18, alpha: 1.0)],
			appearance: "dark"
		)
		layout.applyTheme(darkSpaceTheme, animated: false)
		precondition(layout.isToastDarkStyle, "dark Space theme must flip toast to dark gradient")
		precondition(layout.toastVisualEffectView.appearance?.name == .darkAqua,
		             "dark Space toast visual effect must lock to .darkAqua appearance")
		precondition(layout.toastShareButton.usesDarkAppearance,
		             "dark Space toast Share button must switch to dark tinted beveled styling")

		// 2b. Axis 3 independence: vibrant indigo has white sidebar ink & dark chrome,
		//     yet renders a light pastel lavender vertical gradient toast with dark ink.
		let darkAppearance = NSAppearance(named: .darkAqua)!
		let lightAppearance = NSAppearance(named: .aqua)!
		let vibrantIndigo = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "5259C0")],
			intensityFactor: 0.90,
			isVibrant: true,
			appearance: nil
		)
		layout.appearance = darkAppearance
		layout.applyTheme(vibrantIndigo, animated: false)
		precondition(BrowserAppearance.usesLightBezelInk(for: vibrantIndigo, effectiveAppearance: darkAppearance),
		             "vibrant indigo sidebar must use white ink")
		precondition(!layout.isToastDarkStyle,
		             "vibrant indigo Copy-URL toast must use light pastel gradient + dark ink independently of sidebar ink and dark chrome")
		precondition(layout.toastVisualEffectView.appearance?.name == .aqua,
		             "vibrant indigo toast must use light .aqua appearance")
		let indigoGrad = (layout.toastSurfaceGradientLayer.colors as? [CGColor]) ?? []
		precondition(indigoGrad.count == 2, "toast surface must render a 2-stop vertical gradient")
		let indigoTop = NSColor(cgColor: indigoGrad[0])!.usingColorSpace(.sRGB)!
		let indigoBot = NSColor(cgColor: indigoGrad[1])!.usingColorSpace(.sRGB)!
		precondition(indigoTop.blueComponent > indigoTop.redComponent + 0.15,
		             "vibrant indigo toast gradient must carry indigo/lavender tint")
		precondition(indigoTop.redComponent > indigoBot.redComponent,
		             "vertical toast gradient top stop must be lighter than bottom stop")

		// 2c. Dark palette Space under explicit Light mode keeps deep dark purple gradient + white ink,
		//     matching Auto/Dark mode identically.
		let darkPurpleAuto = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "4E3A5A")],
			intensityFactor: 0.90,
			isVibrant: true,
			appearance: nil
		)
		let darkPurpleLight = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "4E3A5A")],
			intensityFactor: 0.90,
			isVibrant: true,
			appearance: "light"
		)
		let darkPurpleAutoPalette = BrowserAppearance.toastPalette(for: darkPurpleAuto, effectiveAppearance: darkAppearance)
		let darkPurpleLightPalette = BrowserAppearance.toastPalette(for: darkPurpleLight, effectiveAppearance: lightAppearance)
		precondition(darkPurpleAutoPalette.isDark && darkPurpleLightPalette.isDark,
		             "dark purple palette must produce deep dark toast under both Auto and explicit Light mode")
		precondition(darkPurpleAutoPalette == darkPurpleLightPalette,
		             "dark purple toast palette must be identical between Auto/Dark and explicit Light mode")
		layout.appearance = lightAppearance
		layout.applyTheme(darkPurpleLight, animated: false)
		precondition(layout.isToastDarkStyle && layout.toastVisualEffectView.appearance?.name == .darkAqua,
		             "dark purple under explicit Light mode must render dark toast")
		precondition(layout.toastShareButton.usesDarkAppearance,
		             "dark purple under explicit Light mode must keep dark Share button")

		// 2d. Vibrant orange under explicit Dark mode keeps light pastel peach gradient + dark ink.
		let orangeDark = SpaceTheme(
			style: .solid,
			colors: [ThemePresetCatalog.rgba(hex: "C6713F")],
			intensityFactor: 0.90,
			isVibrant: true,
			appearance: "dark"
		)
		layout.applyTheme(orangeDark, animated: false)
		precondition(!layout.isToastDarkStyle,
		             "vibrant orange under explicit Dark mode must still use light pastel peach toast + dark ink")
		let orangeTop = NSColor(cgColor: ((layout.toastSurfaceGradientLayer.colors as? [CGColor]) ?? [])[0])!.usingColorSpace(.sRGB)!
		precondition(orangeTop.redComponent > orangeTop.blueComponent + 0.15,
		             "vibrant orange toast gradient must carry warm peach tint")

		// 3. Auto Space theme adapts dynamically to effectiveAppearance polarity.
		layout.applyTheme(.default, animated: false)
		layout.appearance = NSAppearance(named: .aqua)
		layout.viewDidChangeEffectiveAppearance()
		precondition(!layout.isToastDarkStyle && layout.toastVisualEffectView.appearance?.name == .aqua,
		             "Auto theme in Light appearance must produce light frosted toast")
		layout.appearance = NSAppearance(named: .darkAqua)
		layout.viewDidChangeEffectiveAppearance()
		precondition(layout.isToastDarkStyle && layout.toastVisualEffectView.appearance?.name == .darkAqua,
		             "Auto theme in Dark appearance must produce dark frosted toast")

		// 4. Re-triggering showToast while visible replaces cleanly without losing interactivity.
		let url2 = URL(string: "https://example.com/updated")!
		layout.showToast("Copied Current URL", duration: 0, shareURL: url2)
		precondition(layout.isToastVisible && layout.activeToastShareURL == url2)
		precondition(layout.toastContainer.isInteractive)

		// 5. Dismiss clears interactivity and transitions to hidden under Reduce Motion.
		layout.dismissToast()
		precondition(!layout.isToastVisible)
		precondition(!layout.toastContainer.isInteractive)
		precondition(layout.toastAnimationPhase == .hidden)
		precondition(layout.toastContainer.isHidden)
	}

	private static func testOverlayMotionAndReduceMotionContracts() {
		defer { ArcMotion.reduceMotionOverride = nil }
		ArcMotion.reduceMotionOverride = true

		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
			styleMask: [.titled, .closable, .resizable],
			backing: .buffered,
			defer: false
		)
		let container = ArcLayoutContainerView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
		window.contentView = container
		container.layoutSubtreeIfNeeded()

		// 1. ArcModalPresenter & CreateProfileModalPresenter respect Reduce Motion & synchronous dismissal.
		guard let modalOverlay = CreateProfileModalPresenter.present(
			in: window,
			existingProfileNames: ["Default"],
			onCreate: { _ in },
			onCancel: {}
		) else {
			preconditionFailure("expected CreateProfileModalPresenter overlay")
		}
		precondition(modalOverlay.transitionState.isPresented,
		             "modal must start presented immediately when Reduce Motion is active")
		precondition(!modalOverlay.isDismissing)
		CreateProfileModalPresenter.dismiss(in: window)
		precondition(modalOverlay.isDismissing)
		precondition(!CreateProfileModalPresenter.isPresented(in: window))
		precondition(modalOverlay.superview == nil,
		             "modal must detach immediately under Reduce Motion")

		// 2. TabSwitcherHUDView reveal, selection update, and clean dismiss.
		let makeItem: (String, String) -> TabSwitcherItem = { title, url in
			TabSwitcherItem(
				id: UUID(),
				title: title,
				urlString: url,
				favicon: nil,
				thumbnail: nil,
				pageThemeColor: nil,
				isLive: true,
				isSleeping: false,
				splitGroupID: nil,
				splitOrientation: .horizontal,
				splitPanes: []
			)
		}
		let items = [
			makeItem("One", "https://one.example/"),
			makeItem("Two", "https://two.example/"),
			makeItem("Three", "https://three.example/")
		]
		container.tabSwitcherHUD.update(items: items, selectedIndex: 1, theme: .default, visible: true)
		precondition(!container.tabSwitcherHUD.isHidden && !container.tabSwitcherHUD.isDismissing)
		precondition(container.tabSwitcherHUD.model.selectedIndex == 1)
		container.tabSwitcherHUD.update(items: items, selectedIndex: 2, theme: .default, visible: true)
		precondition(container.tabSwitcherHUD.model.selectedIndex == 2)
		container.tabSwitcherHUD.update(items: [], selectedIndex: 0, theme: .default, visible: false)
		precondition(container.tabSwitcherHUD.isHidden && !container.tabSwitcherHUD.isDismissing)
		precondition(container.tabSwitcherHUD.panelFrame == .zero)

		// 3. StageFindBarView & StageOverlayHostView presentation and clean dismiss.
		var findState = TabFindState()
		findState.isVisible = true
		findState.query = "Arc"
		container.stage.setFindState(findState)
		precondition(container.stage.findModel.isPresented && container.stage.findModel.shouldRenderContent)
		precondition(!container.stage.overlayHostView.isHidden)
		findState.isVisible = false
		container.stage.setFindState(findState)
		precondition(!container.stage.findModel.isPresented && !container.stage.findModel.isAnimatingDismissal)
		precondition(container.stage.overlayHostView.isHidden)

		// 4. StagePeekContainerView open & dismiss detach cleanly under Reduce Motion.
		container.stage.setPeekPresented(true, url: "https://example.com", title: "Example")
		precondition(container.stage.peekModel.isPresented && !container.stage.peekContainerView.isHidden)
		precondition(container.stage.peekContainerView.superview === container.stage)
		container.stage.setPeekPresented(false)
		precondition(!container.stage.peekModel.isPresented && !container.stage.peekContainerView.isDismissing)
		precondition(container.stage.peekContainerView.isHidden)
		precondition(container.stage.peekContainerView.superview == nil)

		// 5. Developer Mode top bar slide & split transitions honor Reduce Motion cleanly.
		container.stage.setDeveloperModeBar(visible: true, animated: true)
		precondition(abs(container.stage.developerModeBarProgress - 1.0) < 0.001)
		precondition(abs(container.stage.developerModeTopBarHostView.alphaValue - 1.0) < 0.001)
		container.stage.setDeveloperModeBar(visible: false, animated: true)
		precondition(abs(container.stage.developerModeBarProgress) < 0.001)
		precondition(container.stage.developerModeTopBarHostView.isHidden)

		let paneA = StagePaneDescriptor(itemID: UUID(), title: "A", urlString: "https://a.example/", isFocused: true)
		let paneB = StagePaneDescriptor(itemID: UUID(), title: "B", urlString: "https://b.example/", isFocused: false)
		container.stage.setSplitPanes([paneA, paneB], ratios: [0.5, 0.5], orientation: .horizontal, theme: .ocean)
		precondition(container.stage.isSplitMode && container.stage.paneViews.count == 2)
		container.stage.setSplitPanes([paneA, paneB], ratios: [0.5, 0.5], orientation: .vertical, theme: .ocean)
		precondition(container.stage.splitOrientation == .vertical && container.stage.paneViews.count == 2)
		container.stage.setSplitPanes([], ratios: [], orientation: .horizontal, theme: .ocean)
		precondition(!container.stage.isSplitMode && container.stage.paneViews.isEmpty)

		// 6. CommandBarView & SidebarInlineURLBarView preserve fixed top anchor and clean reset.
		container.commandBar.show(newTab: true, value: "")
		let initialTop = container.commandBar.panelFrame.maxY
		precondition(!container.commandBar.isHidden && initialTop > 0)
		container.commandBar.dismiss()
		precondition(container.commandBar.isHidden)

		container.inlineURLBar.show(value: "https://example.com")
		precondition(!container.inlineURLBar.isHidden)
		container.inlineURLBar.dismiss()
		precondition(container.inlineURLBar.isHidden)
	}

	private static func testNavigationHistoryPreviewNonClippingPanelSizing() {
		defer { ArcMotion.reduceMotionOverride = nil }
		ArcMotion.reduceMotionOverride = true

		let window = NSWindow(
			contentRect: NSRect(x: 100, y: 100, width: 900, height: 640),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let anchorView = NSView(frame: NSRect(x: 180, y: 580, width: 24, height: 24))
		window.contentView?.addSubview(anchorView)

		let controller = NavigationHistoryPreviewController()
		let ownerID = UUID()

		let shortEntry = NavigationHistoryPreviewEntry(
			index: 0,
			title: "Docs",
			url: "https://example.com/docs",
			favicon: nil
		)
		controller.scheduleShow(
			ownerID: ownerID,
			entry: shortEntry,
			anchorView: anchorView,
			isDark: false,
			delay: 0
		)
		guard let shortPanel = controller.activePanel else {
			preconditionFailure("expected NavigationHistoryPreviewPanel for short title")
		}
		let shortSize = shortPanel.frame.size
		precondition(shortSize.width > 92 && shortSize.height > 54,
		             "NavigationHistoryPreviewPanel must not collapse to clipped 84x48 floor, got \(shortSize)")

		let longEntry = NavigationHistoryPreviewEntry(
			index: 1,
			title: "Chrome Web Store - Extensions",
			url: "https://chromewebstore.google.com/",
			favicon: nil
		)
		controller.scheduleShow(
			ownerID: ownerID,
			entry: longEntry,
			anchorView: anchorView,
			isDark: true,
			delay: 0
		)
		guard let longPanel = controller.activePanel else {
			preconditionFailure("expected NavigationHistoryPreviewPanel for long title")
		}
		let longSize = longPanel.frame.size
		precondition(longSize.width > shortSize.width + 40,
		             "longer navigation preview title must expand panel width without clipping (short=\(shortSize.width), long=\(longSize.width))")
		precondition(longSize.width > 180 && longSize.height > 54,
		             "long navigation preview panel must fit full content + shadow padding, got \(longSize)")

		controller.cancelOrHide(ownerID: ownerID)
		precondition(!controller.isVisible && controller.activePanel == nil && controller.activeEntry == nil)
	}
}
