import AppKit
import QuartzCore
import SwiftUI

// MARK: - Shared Floating Theme Picker Panel Controller

final class SpaceThemePickerPanelController {
	enum DismissReason: Equatable {
		case escapeKey
		case outsideClick
		case appResignedActive
		case explicit
	}

	private static let minimumPanelHeight: CGFloat = 396

	private(set) var panel: FloatingThemePickerPanel?
	private(set) var cardContainer: FloatingThemePickerCardContainerView?
	private var hostingView: NSHostingView<SidebarThemePickerPopover>?
	private weak var anchorView: NSView?
	private weak var attachedParentWindow: NSWindow?
	private var activeAnchorPointInCard: CGPoint = .zero
	private var exitingPanel: FloatingThemePickerPanel?
	private weak var exitingParentWindow: NSWindow?
	private var exitDismissTimer: Timer?
	private var localEventMonitor: Any?
	private var resignObserver: NSObjectProtocol?
	private var parentCloseObserver: NSObjectProtocol?
	private var onDismiss: ((DismissReason) -> Void)?

	var isPresented: Bool { panel != nil }

	deinit {
		teardownExitingPanel()
		dismiss(reason: .explicit, animated: false, notify: false)
	}

	func present(
		content: SidebarThemePickerPopover,
		anchorView: NSView,
		sidebarView: NSView?,
		parentWindow: NSWindow,
		isDark: Bool,
		onDismiss: @escaping (DismissReason) -> Void
	) {
		teardownExitingPanel()
		dismiss(reason: .explicit, animated: false, notify: false)

		let hosting = NSHostingView(rootView: content)
		if #available(macOS 13.0, *) {
			hosting.sizingOptions = .preferredContentSize
		}
		hosting.wantsLayer = true
		hosting.layer?.backgroundColor = NSColor.clear.cgColor
		let fitting = hosting.fittingSize
		let panelSize = CGSize(
			width: max(SidebarThemePickerPopover.panelWidth, fitting.width),
			height: max(Self.minimumPanelHeight, fitting.height)
		)

		let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorInScreen = parentWindow.convertToScreen(anchorInWindow)
		let sidebarInScreen = sidebarView.map { view in
			parentWindow.convertToScreen(view.convert(view.bounds, to: nil))
		}
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(
			forAnchorRect: anchorInScreen,
			parentWindow: parentWindow
		)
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
		panel.appearance = parentWindow.appearance
		panel.shadowContainerView = cardContainer
		panel.updateShadowAppearance(isDark: isDark)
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
			self?.dismiss(reason: .escapeKey, animated: true, notify: true)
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
		self.anchorView = anchorView
		self.attachedParentWindow = parentWindow
		self.activeAnchorPointInCard = anchorPointInCard
		self.onDismiss = onDismiss
		installMonitors(for: parentWindow)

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

	func updateShadowAppearance(isDark: Bool) {
		panel?.updateShadowAppearance(isDark: isDark)
	}

	func dismiss(reason: DismissReason, animated: Bool = true, notify: Bool = true) {
		removeMonitors()
		let closingPanel = panel
		let closingCard = cardContainer
		let closingParent = attachedParentWindow
		let closingAnchor = activeAnchorPointInCard
		let dismissCallback = onDismiss
		panel = nil
		cardContainer = nil
		hostingView = nil
		anchorView = nil
		attachedParentWindow = nil
		onDismiss = nil

		if notify {
			dismissCallback?(reason)
		}

		guard let closingPanel else { return }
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

	private func teardownExitingPanel() {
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

	private func installMonitors(for parentWindow: NSWindow) {
		removeMonitors()
		localEventMonitor = NSEvent.addLocalMonitorForEvents(
			matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
		) { [weak self] event in
			guard let self, let panel = self.panel else { return event }
			if event.type == .keyDown {
				let mods = event.modifierFlags.intersection([.command, .control, .option])
				if event.keyCode == 53,
				   mods.isEmpty,
				   !IMECompositionGuard.hasActiveMarkedText(in: event.window ?? panel),
				   event.window === panel || event.window === self.attachedParentWindow {
					self.dismiss(reason: .escapeKey, animated: true, notify: true)
					return nil
				}
				return event
			}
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
				self.dismiss(reason: .outsideClick, animated: true, notify: true)
				return clickedAnchor ? nil : event
			} else if let cardContainer = self.cardContainer {
				let pointInCard = cardContainer.convert(event.locationInWindow, from: nil)
				if !cardContainer.bounds.contains(pointInCard) {
					self.dismiss(reason: .outsideClick, animated: true, notify: true)
				}
			}
			return event
		}
		resignObserver = NotificationCenter.default.addObserver(
			forName: NSApplication.didResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?.dismiss(reason: .appResignedActive, animated: true, notify: true)
		}
		parentCloseObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.willCloseNotification,
			object: parentWindow,
			queue: .main
		) { [weak self] _ in
			self?.dismiss(reason: .explicit, animated: false, notify: true)
		}
	}

	private func removeMonitors() {
		if let localEventMonitor {
			NSEvent.removeMonitor(localEventMonitor)
			self.localEventMonitor = nil
		}
		if let resignObserver {
			NotificationCenter.default.removeObserver(resignObserver)
			self.resignObserver = nil
		}
		if let parentCloseObserver {
			NotificationCenter.default.removeObserver(parentCloseObserver)
			self.parentCloseObserver = nil
		}
	}

	static func findSidebarAncestor(from view: NSView) -> NSView? {
		var cursor: NSView? = view
		while let current = cursor {
			if current is SidebarContainerView {
				return current
			}
			cursor = current.superview
		}
		return nil
	}
}

// MARK: - Space Header Context Menu & Icon/Theme Picker Controller

final class SpaceHeaderMenuController {
	private(set) var isMenuOpen: Bool = false
	private var menuCoordinator: SpaceHeaderContextMenuCoordinator?
	private var iconPickerPresenter: AnchoredPanelPresenter?
	private(set) var themePickerController: SpaceThemePickerPanelController?
	private var themePickerSpaceID: UUID?
	private var suppressThemeCommit = false
	private var pendingDraftIcon: String = ""
	private var pendingDraftTheme: SpaceTheme = .default

	var onStateChanged: (() -> Void)?
	var onRequestRename: (() -> Void)?

	var isAnyPickerOpen: Bool {
		iconPickerPresenter != nil || (themePickerController?.isPresented ?? false)
	}

	func buildSpaceMenu(
		for space: SpaceRecord,
		anchorView: NSView,
		in headerView: SpaceHeaderView
	) -> NSMenu? {
		guard let model = headerView.model else { return nil }
		let actions = SidebarSpaceMenuActions(
			onChangeIcon: { [weak self, weak anchorView, weak headerView] in
				DispatchQueue.main.async {
					guard let self, let anchorView, let headerView else { return }
					self.presentIconPicker(for: space, anchorView: anchorView, in: headerView)
				}
			},
			onRename: { [weak self] in
				DispatchQueue.main.async {
					self?.onRequestRename?()
				}
			},
			onEditTheme: { [weak self, weak anchorView, weak headerView] in
				DispatchQueue.main.async {
					guard let self, let anchorView, let headerView else { return }
					self.presentThemePicker(for: space, anchorView: anchorView, in: headerView)
				}
			},
			onSelectProfile: { [weak model] profileID in
				model?.reassignSpaceProfile(space.id, to: profileID)
			},
			onNewProfile: { [weak model] in
				model?.requestCreateProfile(assigningToSpaceID: space.id)
			},
			onNewFolder: { [weak model] in
				model?.createFolder(title: "New Folder", spaceID: space.id, parentFolderID: nil)
			},
			onExportIntoSpace: { [weak model] targetSpaceID in
				model?.exportSpaceIntoFolder(space.id, targetSpaceID: targetSpaceID)
			},
			onManageSpaces: { [weak model] in
				model?.openLibrary(tab: .spaces)
			},
			onToggleSpaceHeaderHidden: { [weak model] in
				model?.toggleSpaceHeaderHidden(space.id)
			},
			onDeleteSpace: { [weak model] in
				model?.deleteSpace(space.id)
			}
		)

		let coordinator = SpaceHeaderContextMenuCoordinator(
			spaceName: space.name,
			currentProfileID: space.profileID,
			profiles: model.snapshot.profiles,
			exportTargetSpaces: model.sameProfileOtherSpaces(for: space.id),
			canDeleteSpace: model.snapshot.spaces.count > 1,
			isSpaceHeaderHidden: model.isSpaceHeaderHidden(space.id),
			actions: actions,
			onOpenChanged: { [weak self] open in
				self?.isMenuOpen = open
				self?.onStateChanged?()
			}
		)
		menuCoordinator = coordinator
		return coordinator.buildMenu()
	}

	func presentIconPicker(for space: SpaceRecord, anchorView: NSView, in headerView: SpaceHeaderView) {
		guard let parentWindow = headerView.window else { return }
		dismissAllPickers(commitTheme: false, in: headerView)
		pendingDraftIcon = space.iconName

		let theme = headerView.activeTheme
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: theme,
			effectiveAppearance: headerView.effectiveAppearance
		)
		let iconBinding = Binding<String>(
			get: { [weak self] in self?.pendingDraftIcon ?? space.iconName },
			set: { [weak self] in self?.pendingDraftIcon = $0 }
		)
		let pickerView = SidebarIconPickerPopover(
			selectedIcon: iconBinding,
			showsReset: !space.iconName.isEmpty,
			theme: theme,
			isDarkSurfaceOverride: isDark,
			onSelect: { [weak self, weak headerView] symbol in
				self?.dismissIconPicker()
				headerView?.model?.updateSpaceTheme(space.id, theme: space.theme, iconName: symbol)
			},
			onReset: { [weak self, weak headerView] in
				self?.dismissIconPicker()
				headerView?.model?.updateSpaceTheme(space.id, theme: space.theme, iconName: "")
			},
			onPreferredSizeChange: { [weak self] newSize in
				self?.iconPickerPresenter?.resizeCard(to: newSize, preservingTopEdge: true)
			}
		)
		.preferredColorScheme(isDark ? .dark : .light)
		.background(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.fill(isDark ? Color(.sRGB, red: 0.14, green: 0.14, blue: 0.16, opacity: 0.98) : Color.white)
		)
		.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.strokeBorder(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10), lineWidth: 0.75)
		)

		let hosting = NSHostingView(rootView: pickerView)
		hosting.sizingOptions = []
		hosting.safeAreaRegions = []
		let fitting = hosting.fittingSize
		let initialTab = SidebarIconPickerLayout.resolvedInitialTab(for: space.iconName)
		let preferredSize = SidebarIconPickerLayout.preferredSize(for: initialTab, hasFolderTint: false)
		let cardSize = NSSize(
			width: max(preferredSize.width, fitting.width.rounded(.up)),
			height: max(preferredSize.height, fitting.height.rounded(.up))
		)
		let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorInScreen = parentWindow.convertToScreen(anchorInWindow)
		let visibleScreen = AnchoredPlacementSolver.visibleScreenFrame(
			forAnchorRect: anchorInScreen,
			parentWindow: parentWindow
		)
		let rawCard = NSRect(
			x: anchorInScreen.maxX + 8,
			y: anchorInScreen.midY - cardSize.height * 0.5,
			width: cardSize.width,
			height: cardSize.height
		)
		let clampedCard = AnchoredPlacementSolver.clampedCardFrame(rawCard, to: visibleScreen, margin: 8)

		let presenter = AnchoredPanelPresenter(configuration: Self.pickerConfiguration(cornerRadius: 12))
		presenter.onDismiss = { [weak self] _ in
			self?.iconPickerPresenter = nil
			self?.onStateChanged?()
		}
		iconPickerPresenter = presenter
		presenter.present(
			cardContentView: hosting,
			cardFrameInScreen: clampedCard,
			parentWindow: parentWindow,
			anchorControlView: anchorView,
			isDark: isDark
		)
		onStateChanged?()
	}

	func presentThemePicker(for space: SpaceRecord, anchorView: NSView, in headerView: SpaceHeaderView) {
		guard let parentWindow = headerView.window else { return }
		dismissAllPickers(commitTheme: false, in: headerView)
		themePickerSpaceID = space.id
		suppressThemeCommit = false
		pendingDraftTheme = space.theme

		let themeBinding = Binding<SpaceTheme>(
			get: { [weak self] in self?.pendingDraftTheme ?? space.theme },
			set: { [weak self] in self?.pendingDraftTheme = $0 }
		)
		let pickerView = SidebarThemePickerPopover(
			theme: themeBinding,
			onLiveChange: { [weak self, weak headerView] updated in
				self?.pendingDraftTheme = updated
				headerView?.model?.previewTheme(updated)
				if let headerView {
					let updatedDark = BrowserAppearance.chromeUsesDarkAppearance(
						for: updated,
						effectiveAppearance: headerView.effectiveAppearance
					)
					self?.themePickerController?.updateShadowAppearance(isDark: updatedDark)
				}
			},
			onCommit: { [weak self, weak headerView] finalTheme in
				guard let self else { return }
				if self.suppressThemeCommit {
					self.suppressThemeCommit = false
					self.themePickerSpaceID = nil
					headerView?.model?.previewTheme(nil)
					return
				}
				guard let targetID = self.themePickerSpaceID else { return }
				self.themePickerSpaceID = nil
				headerView?.model?.updateSpaceTheme(targetID, theme: finalTheme, iconName: nil)
			}
		)

		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: headerView.activeTheme,
			effectiveAppearance: headerView.effectiveAppearance
		)
		let controller = SpaceThemePickerPanelController()
		themePickerController = controller
		controller.present(
			content: pickerView,
			anchorView: anchorView,
			sidebarView: SpaceThemePickerPanelController.findSidebarAncestor(from: headerView),
			parentWindow: parentWindow,
			isDark: isDark,
			onDismiss: { [weak self, weak headerView] reason in
				guard let self else { return }
				let committed = self.pendingDraftTheme
				let targetID = self.themePickerSpaceID
				let shouldRevert = self.suppressThemeCommit || reason == .escapeKey
				self.themePickerSpaceID = nil
				self.suppressThemeCommit = shouldRevert
				self.onStateChanged?()
				if shouldRevert {
					headerView?.model?.previewTheme(nil)
				} else if let targetID {
					headerView?.model?.updateSpaceTheme(targetID, theme: committed, iconName: nil)
				}
			}
		)
		onStateChanged?()
	}

	func dismissAllPickers(commitTheme: Bool, in headerView: SpaceHeaderView?) {
		dismissIconPicker()
		if let controller = themePickerController, controller.isPresented {
			let targetID = themePickerSpaceID
			let committed = pendingDraftTheme
			suppressThemeCommit = !commitTheme
			themePickerSpaceID = nil
			controller.dismiss(reason: .explicit, animated: false, notify: false)
			if commitTheme, let targetID {
				headerView?.model?.updateSpaceTheme(targetID, theme: committed, iconName: nil)
			} else if !commitTheme {
				headerView?.model?.scheduleDeferredThemePreviewClear()
			}
		}
		onStateChanged?()
	}

	private func dismissIconPicker() {
		iconPickerPresenter?.hide(notify: false)
		iconPickerPresenter = nil
		onStateChanged?()
	}

	private static func pickerConfiguration(cornerRadius: CGFloat) -> AnchoredPanelConfiguration {
		var config = AnchoredPanelConfiguration()
		config.level = .popUpMenu
		config.keyWithoutMain = true
		config.dismissOnParentResignKey = false
		config.hidesOnDeactivate = true
		config.attachesAsChildWindow = true
		config.locksFloatingSidebarAutoHide = true
		config.shadowStyle = .evenOddCutout(padding: 24, cornerRadius: cornerRadius)
		config.dismissMode = .outsideCardClickOnly
		return config
	}
}

// MARK: - Space Header Native Context Menu Coordinator

private final class SpaceHeaderContextMenuCoordinator: NSObject, NSMenuDelegate {
	let spaceName: String
	let currentProfileID: UUID
	let profiles: [ProfileRecord]
	let exportTargetSpaces: [SidebarSpaceItem]
	let canDeleteSpace: Bool
	let isSpaceHeaderHidden: Bool
	let actions: SidebarSpaceMenuActions
	let onOpenChanged: (Bool) -> Void

	init(
		spaceName: String,
		currentProfileID: UUID,
		profiles: [ProfileRecord],
		exportTargetSpaces: [SidebarSpaceItem],
		canDeleteSpace: Bool,
		isSpaceHeaderHidden: Bool,
		actions: SidebarSpaceMenuActions,
		onOpenChanged: @escaping (Bool) -> Void
	) {
		self.spaceName = spaceName
		self.currentProfileID = currentProfileID
		self.profiles = profiles
		self.exportTargetSpaces = exportTargetSpaces
		self.canDeleteSpace = canDeleteSpace
		self.isSpaceHeaderHidden = isSpaceHeaderHidden
		self.actions = actions
		self.onOpenChanged = onOpenChanged
	}

	func buildMenu() -> NSMenu {
		let menu = NSMenu(title: "Space Options")
		menu.autoenablesItems = false
		menu.delegate = self

		func add(_ title: String, selector: Selector, enabled: Bool = true, represented: Any? = nil) {
			let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
			item.target = self
			item.isEnabled = enabled
			item.representedObject = represented
			menu.addItem(item)
		}

		add("Change Space Icon…", selector: #selector(handleChangeIcon))
		add("Rename Space…", selector: #selector(handleRename))
		add("Edit Theme Color…", selector: #selector(handleEditTheme))

		let profileParent = NSMenuItem(title: "Set Profile", action: nil, keyEquivalent: "")
		let profileMenu = NSMenu(title: "Set Profile")
		profileMenu.autoenablesItems = false
		for profile in profiles {
			let item = NSMenuItem(title: profile.name, action: #selector(handleSelectProfile(_:)), keyEquivalent: "")
			item.target = self
			item.representedObject = profile.id
			item.state = (profile.id == currentProfileID) ? .on : .off
			profileMenu.addItem(item)
		}
		profileMenu.addItem(NSMenuItem.separator())
		let newProfile = NSMenuItem(title: "New Profile…", action: #selector(handleNewProfile), keyEquivalent: "")
		newProfile.target = self
		profileMenu.addItem(newProfile)
		profileParent.submenu = profileMenu
		menu.addItem(profileParent)

		menu.addItem(NSMenuItem.separator())
		add("New Folder", selector: #selector(handleNewFolder))

		menu.addItem(NSMenuItem.separator())
		let exportTitle = "Export “\(spaceName)” into Folder"
		if !exportTargetSpaces.isEmpty {
			let exportParent = NSMenuItem(title: exportTitle, action: nil, keyEquivalent: "")
			let exportMenu = NSMenu(title: "Export")
			exportMenu.autoenablesItems = false
			for target in exportTargetSpaces {
				let item = NSMenuItem(title: target.name, action: #selector(handleExport(_:)), keyEquivalent: "")
				item.target = self
				item.representedObject = target.id
				item.image = SidebarSpaceMenuIconImage.image(for: target)
				exportMenu.addItem(item)
			}
			exportParent.submenu = exportMenu
			menu.addItem(exportParent)
		} else {
			let disabled = NSMenuItem(title: exportTitle, action: nil, keyEquivalent: "")
			disabled.isEnabled = false
			menu.addItem(disabled)
		}

		if actions.onToggleSpaceHeaderHidden != nil {
			add(isSpaceHeaderHidden ? "Show Space Header" : "Hide Space Header", selector: #selector(handleToggleHeaderHidden))
		}
		if actions.onManageSpaces != nil {
			menu.addItem(NSMenuItem.separator())
			add("Manage Spaces…", selector: #selector(handleManageSpaces))
		}
		menu.addItem(NSMenuItem.separator())
		add("Delete Space", selector: #selector(handleDeleteSpace), enabled: canDeleteSpace)
		return menu
	}

	func menuWillOpen(_ menu: NSMenu) { onOpenChanged(true) }
	func menuDidClose(_ menu: NSMenu) {
		DispatchQueue.main.async { [onOpenChanged] in onOpenChanged(false) }
	}

	@objc private func handleChangeIcon() { actions.onChangeIcon() }
	@objc private func handleRename() { actions.onRename() }
	@objc private func handleEditTheme() { actions.onEditTheme() }
	@objc private func handleSelectProfile(_ sender: NSMenuItem) {
		if let id = sender.representedObject as? UUID { actions.onSelectProfile(id) }
	}
	@objc private func handleNewProfile() { actions.onNewProfile() }
	@objc private func handleNewFolder() { actions.onNewFolder() }
	@objc private func handleExport(_ sender: NSMenuItem) {
		if let id = sender.representedObject as? UUID { actions.onExportIntoSpace(id) }
	}
	@objc private func handleToggleHeaderHidden() { actions.onToggleSpaceHeaderHidden?() }
	@objc private func handleManageSpaces() { actions.onManageSpaces?() }
	@objc private func handleDeleteSpace() { actions.onDeleteSpace() }
}
