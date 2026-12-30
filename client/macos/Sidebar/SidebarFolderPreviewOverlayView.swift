import AppKit
import QuartzCore
import SwiftUI

enum SidebarFolderPreviewLogic {
	private static let fullRelativeFormatter: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .full
		return formatter
	}()

	static func flattenedTabs(in folder: SidebarTreeNode) -> [SidebarTreeNode] {
		var result: [SidebarTreeNode] = []
		func collect(_ nodes: [SidebarTreeNode]) {
			for node in nodes {
				if node.kind == .tab {
					result.append(node)
				} else if !node.children.isEmpty {
					collect(node.children)
				}
			}
		}
		collect(folder.children)
		return result
	}

	static func filteredTabs(in folder: SidebarTreeNode, matching query: String) -> [SidebarTreeNode] {
		let tabs = flattenedTabs(in: folder)
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return tabs }
		return tabs.filter { tab in
			tab.title.localizedCaseInsensitiveContains(trimmed)
				|| (tab.urlString?.localizedCaseInsensitiveContains(trimmed) ?? false)
				|| (tab.anchorURL?.localizedCaseInsensitiveContains(trimmed) ?? false)
		}
	}

	static func relativeAgeText(for date: Date, relativeTo referenceDate: Date = Date()) -> String {
		let elapsed = referenceDate.timeIntervalSince(date)
		if elapsed < 60 {
			return "Just now"
		}
		return fullRelativeFormatter.localizedString(for: date, relativeTo: referenceDate)
	}
}

/// Pure neutral macOS System Light/Dark palette matching Original Arc's PreviewView
/// and PopoverBackgroundView, completely independent of Space theme color or appearance.
struct FolderPreviewPalette: Equatable {
	let isDark: Bool

	var background: NSColor {
		isDark
			? NSColor(srgbRed: 0.129, green: 0.133, blue: 0.133, alpha: 1.0)
			: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
	}

	var outerBorder: NSColor {
		isDark
			? NSColor.black.withAlphaComponent(0.90)
			: NSColor.black.withAlphaComponent(0.34)
	}

	var innerBorder: NSColor {
		isDark
			? NSColor.white.withAlphaComponent(0.23)
			: NSColor.clear
	}

	var basePrimary: NSColor {
		isDark ? NSColor.white : NSColor.black
	}

	var primaryText: NSColor {
		isDark
			? NSColor(white: 1.0, alpha: 0.94)
			: NSColor(white: 0.0, alpha: 0.86)
	}

	var timestampText: NSColor {
		isDark
			? NSColor(white: 1.0, alpha: 0.50)
			: NSColor(white: 0.0, alpha: 0.50)
	}

	var searchIcon: NSColor {
		isDark
			? NSColor(white: 1.0, alpha: 0.55)
			: NSColor(white: 0.0, alpha: 0.55)
	}

	var searchPlaceholder: NSColor {
		isDark
			? NSColor(white: 1.0, alpha: 0.45)
			: NSColor(white: 0.0, alpha: 0.44)
	}

	var divider: NSColor {
		basePrimary.withAlphaComponent(0.13)
	}

	var rowHoverOrSelectedFill: NSColor {
		basePrimary.withAlphaComponent(0.08)
	}

	var rowHoverAndSelectedFill: NSColor {
		basePrimary.withAlphaComponent(0.16)
	}

	var faviconTint: NSColor {
		isDark
			? NSColor(white: 1.0, alpha: 0.60)
			: NSColor(white: 0.0, alpha: 0.55)
	}
}

final class SidebarFolderPreviewModel: ObservableObject {
	@Published var folderID: UUID?
	@Published var folderTitle: String = ""
	@Published var tabs: [SidebarTreeNode] = []
	@Published var query: String = "" {
		didSet {
			if oldValue != query {
				selectedIndex = 0
				onContentSizeChanged?()
			}
		}
	}
	@Published var selectedIndex: Int = 0
	@Published var hoveredRowID: UUID?
	@Published var keyboardSelectionToken: Int = 0
	@Published var palette: FolderPreviewPalette = FolderPreviewPalette(isDark: false)
	@Published var presentationToken: Int = 0

	var onSelectTab: ((UUID) -> Void)?
	var onDismiss: ((Bool) -> Void)?
	var onFieldReady: ((NSTextField) -> Void)?
	var onWillFocusSearch: ((NSResponder?) -> Void)?
	var onSearchFocusChanged: ((Bool) -> Void)?
	var onSearchUserInteracted: (() -> Void)?
	var onContentSizeChanged: (() -> Void)?

	var filteredTabs: [SidebarTreeNode] {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return tabs }
		return tabs.filter { tab in
			tab.title.localizedCaseInsensitiveContains(trimmed)
				|| (tab.urlString?.localizedCaseInsensitiveContains(trimmed) ?? false)
				|| (tab.anchorURL?.localizedCaseInsensitiveContains(trimmed) ?? false)
		}
	}

	func update(folder: SidebarTreeNode, resetQuery: Bool) {
		folderID = folder.id
		folderTitle = folder.title.isEmpty ? "Folder" : folder.title
		tabs = SidebarFolderPreviewLogic.flattenedTabs(in: folder)
		if resetQuery {
			query = ""
			selectedIndex = 0
			hoveredRowID = nil
			presentationToken &+= 1
		} else {
			clampSelection()
		}
	}

	func moveSelection(by delta: Int) {
		let count = filteredTabs.count
		guard count > 0 else {
			selectedIndex = 0
			return
		}
		selectedIndex = (selectedIndex + delta + count) % count
		keyboardSelectionToken &+= 1
	}

	func clampSelection() {
		let count = filteredTabs.count
		if count == 0 {
			selectedIndex = 0
		} else {
			selectedIndex = min(max(0, selectedIndex), count - 1)
		}
	}

	func submitSelection() {
		let list = filteredTabs
		guard list.indices.contains(selectedIndex) else { return }
		onSelectTab?(list[selectedIndex].id)
	}
}

final class SidebarFolderPreviewOverlayView: NSView {
	static let cardWidth: CGFloat = DesignTokens.Overlay.folderPreviewCardWidth
	static let cardRadius: CGFloat = DesignTokens.Overlay.folderPreviewCardRadius
	static let innerBorderRadius: CGFloat = 11.0
	static let searchBarHeight: CGFloat = DesignTokens.Overlay.folderPreviewSearchBarHeight
	static let rowHeight: CGFloat = DesignTokens.Overlay.folderPreviewRowHeight
	static let maxCardHeight: CGFloat = DesignTokens.Overlay.folderPreviewMaxCardHeight
	static let maxListHeight: CGFloat = maxCardHeight - searchBarHeight
	static let listOuterPadding: CGFloat = 4.0
	static let rowSpacing: CGFloat = 1.0
	static let sidebarHorizontalOverlap: CGFloat = 4.0
	static let windowVerticalClampMargin: CGFloat = 18.0
	static let trackingBridgeLeftInset: CGFloat = 40.0

	static let shadowOpacity: Float = 0.40
	static let shadowRadius: CGFloat = 16.0
	static let shadowOffset = CGSize(width: 0, height: -5.0)

	static let popInScale: CGFloat = 0.90
	static let popInDuration: CFTimeInterval = 0.16
	static let dismissDuration: CFTimeInterval = 0.11
	static let popInScaleAnimationKey = "folderPreviewPopInScale"
	static let popInOpacityAnimationKey = "folderPreviewPopInOpacity"
	static let dismissScaleAnimationKey = "folderPreviewDismissScale"
	static let dismissOpacityAnimationKey = "folderPreviewDismissOpacity"

	let previewModel = SidebarFolderPreviewModel()
	var onHoverChanged: ((Bool) -> Void)?
	var onSelectTab: ((UUID) -> Void)?
	var onRequestDismiss: ((Bool) -> Void)?
	var onSearchFocusChanged: ((Bool) -> Void)?
	var onSearchPinChanged: ((Bool) -> Void)?
	var onDidDismissWithFocus: (() -> Void)?
	var allowsOffscreenAnimationForTesting = false

	private let panel = NSView()
	private let panelContent = NSView()
	private let innerBorderLayer = CALayer()
	private let outerBorderLayer = CALayer()
	private var content: NSHostingView<SidebarFolderPreviewCardView>?
	private weak var searchField: NSTextField?
	private weak var previousFirstResponder: NSResponder?
	private var panelTracking: NSTrackingArea?
	private var outsideClickMonitor: Any?
	private var windowResignKeyObserver: NSObjectProtocol?
	private var appResignActiveObserver: NSObjectProtocol?
	private var anchorX: CGFloat = 0
	private var anchorMidYFromTop: CGFloat = 0
	private var bridgeApexInWindow: NSPoint?
	private var isAutoFocusingSearchField = false
	private var isSearchPinned = false
	private var animationGeneration: UInt64 = 0
	private(set) var isDismissing = false
	private(set) var isSearchFieldFocused = false
	private(set) var panelFrame: NSRect = .zero
	private(set) var panelAnchorNormalizedY: CGFloat = 0.5

	var isEffectivelyVisible: Bool { !isHidden && !isDismissing }
	var panelLayer: CALayer? { panel.layer }
	var contentBackgroundLayer: CALayer? { panelContent.layer }
	var outerBorderOverlayLayer: CALayer { outerBorderLayer }
	var innerBorderOverlayLayer: CALayer { innerBorderLayer }
	var currentPanelTrackingRect: NSRect? { panelTracking?.rect }

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		if #available(macOS 14.0, *) {
			clipsToBounds = false
		}
		layer?.masksToBounds = false
		isHidden = true

		panel.wantsLayer = true
		if #available(macOS 14.0, *) {
			panel.clipsToBounds = false
		}
		panel.layer?.masksToBounds = false
		panel.layer?.zPosition = 8.0
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = Self.shadowOpacity
		panel.layer?.shadowRadius = Self.shadowRadius
		panel.layer?.shadowOffset = Self.shadowOffset
		addSubview(panel)

		panelContent.wantsLayer = true
		panelContent.layer?.masksToBounds = true
		panelContent.layer?.cornerRadius = Self.cardRadius
		panelContent.layer?.cornerCurve = .continuous
		panelContent.layer?.borderWidth = 0
		panel.addSubview(panelContent)

		innerBorderLayer.masksToBounds = false
		innerBorderLayer.backgroundColor = nil
		innerBorderLayer.cornerRadius = Self.innerBorderRadius
		innerBorderLayer.cornerCurve = .continuous
		innerBorderLayer.borderWidth = 1.0
		innerBorderLayer.zPosition = 9.0
		panel.layer?.addSublayer(innerBorderLayer)

		outerBorderLayer.masksToBounds = false
		outerBorderLayer.backgroundColor = nil
		outerBorderLayer.cornerRadius = Self.cardRadius
		outerBorderLayer.cornerCurve = .continuous
		outerBorderLayer.zPosition = 10.0
		panel.layer?.addSublayer(outerBorderLayer)

		previewModel.onSelectTab = { [weak self] tabID in
			self?.onSelectTab?(tabID)
		}
		previewModel.onDismiss = { [weak self] restoreFocus in
			self?.onRequestDismiss?(restoreFocus)
		}
		previewModel.onFieldReady = { [weak self] field in
			guard let self else { return }
			self.searchField = field
			if self.isEffectivelyVisible && !self.isSearchFieldFocused {
				self.focusSearchFieldIfPossible()
			}
		}
		previewModel.onWillFocusSearch = { [weak self] responder in
			self?.capturePreviousFirstResponder(responder)
		}
		previewModel.onSearchFocusChanged = { [weak self] focused in
			self?.handleSearchFocusChanged(focused)
		}
		previewModel.onSearchUserInteracted = { [weak self] in
			self?.setSearchPinned(true)
		}
		previewModel.onContentSizeChanged = { [weak self] in
			guard let self, self.isEffectivelyVisible else { return }
			self.needsLayout = true
			self.layoutSubtreeIfNeeded()
		}

		updateAppearance()
	}

	private func ensureContentHosted() {
		guard content == nil else { return }
		let hosting = NSHostingView(rootView: SidebarFolderPreviewCardView(model: previewModel))
		if #available(macOS 13.0, *) { hosting.sizingOptions = [] }
		if #available(macOS 13.3, *) { hosting.safeAreaRegions = [] }
		hosting.wantsLayer = true
		hosting.layer?.backgroundColor = NSColor.clear.cgColor
		hosting.layer?.isOpaque = false
		panelContent.addSubview(hosting)
		content = hosting
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	deinit {
		removeOutsideClickMonitor()
		removeLifecycleObservers()
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			removeOutsideClickMonitor()
			removeLifecycleObservers()
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if let window {
			installLifecycleObservers(for: window)
			updateAppearance()
			updateBorderLayers()
		} else {
			removeLifecycleObservers()
		}
	}

	override func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		updateBorderLayers()
	}

	private func installLifecycleObservers(for window: NSWindow) {
		removeLifecycleObservers()
		windowResignKeyObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didResignKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			guard let self, self.isEffectivelyVisible else { return }
			if let onRequestDismiss = self.onRequestDismiss {
				onRequestDismiss(false)
			} else {
				self.hide(restoreFocus: false, animated: false)
			}
		}
		appResignActiveObserver = NotificationCenter.default.addObserver(
			forName: NSApplication.didResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			guard let self, self.isEffectivelyVisible else { return }
			if let onRequestDismiss = self.onRequestDismiss {
				onRequestDismiss(false)
			} else {
				self.hide(restoreFocus: false, animated: false)
			}
		}
	}

	private func removeLifecycleObservers() {
		if let windowResignKeyObserver {
			NotificationCenter.default.removeObserver(windowResignKeyObserver)
			self.windowResignKeyObserver = nil
		}
		if let appResignActiveObserver {
			NotificationCenter.default.removeObserver(appResignActiveObserver)
			self.appResignActiveObserver = nil
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func resolvedSystemIsDark() -> Bool {
		let resolved: NSAppearance
		if appearance != nil || window != nil {
			resolved = effectiveAppearance
		} else {
			resolved = NSApp?.effectiveAppearance ?? effectiveAppearance
		}
		return resolved.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
	}

	private func resolvedBackingScaleFactor() -> CGFloat {
		let raw = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
		return max(1.0, raw)
	}

	private func updateAppearance() {
		let palette = FolderPreviewPalette(isDark: resolvedSystemIsDark())
		previewModel.palette = palette
		panelContent.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		panelContent.layer?.backgroundColor = palette.background.cgColor
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = Self.shadowOpacity
		panel.layer?.shadowRadius = Self.shadowRadius
		panel.layer?.shadowOffset = Self.shadowOffset
		outerBorderLayer.borderColor = palette.outerBorder.cgColor
		innerBorderLayer.borderColor = palette.innerBorder.cgColor
		innerBorderLayer.isHidden = !palette.isDark
		CATransaction.commit()
		updateBorderLayers()
	}

	private func updateBorderLayers() {
		let scale = resolvedBackingScaleFactor()
		let outerWidth = 1.0 / scale
		let panelBounds = CGRect(origin: .zero, size: panelFrame.size)

		CATransaction.begin()
		CATransaction.setDisableActions(true)
		outerBorderLayer.contentsScale = scale
		outerBorderLayer.borderWidth = outerWidth
		outerBorderLayer.cornerRadius = Self.cardRadius
		outerBorderLayer.frame = panelBounds

		innerBorderLayer.contentsScale = scale
		innerBorderLayer.borderWidth = 1.0
		innerBorderLayer.cornerRadius = Self.innerBorderRadius
		innerBorderLayer.frame = panelBounds.insetBy(dx: outerWidth, dy: outerWidth)
		CATransaction.commit()
	}

	/// Original Arc's folder hover preview card is 100% independent of Space theme color
	/// and polarity. Keep this entrypoint so callers refresh system appearance cleanly.
	func applyTheme(_ theme: SpaceTheme) {
		_ = theme
		updateAppearance()
	}

	private func shouldRunTransitionAnimations(animated: Bool) -> Bool {
		guard animated, !ArcMotion.shouldReduceMotion else { return false }
		return allowsOffscreenAnimationForTesting || window?.isVisible == true
	}

	func present(
		folder: SidebarTreeNode,
		theme: SpaceTheme = .default,
		sidebarRightX: CGFloat,
		rowMidYFromTop: CGFloat,
		animated: Bool = true
	) {
		_ = theme
		ensureContentHosted()

		let wasHidden = isHidden
		let wasDismissing = isDismissing
		var capturedTransform = CATransform3DMakeScale(Self.popInScale, Self.popInScale, 1.0)
		var capturedOpacity: Float = 0.0

		animationGeneration &+= 1
		if wasDismissing {
			if let presentation = panel.layer?.presentation() {
				capturedTransform = presentation.transform
				capturedOpacity = presentation.opacity
			}
			isDismissing = false
			removePanelAnimations()
		}

		let switchedFolder = wasHidden || wasDismissing || previewModel.folderID != folder.id
		if wasHidden || wasDismissing {
			capturePreviousFirstResponder(window?.firstResponder)
			setSearchPinned(false)
		}

		anchorX = sidebarRightX - Self.sidebarHorizontalOverlap
		anchorMidYFromTop = rowMidYFromTop
		previewModel.update(folder: folder, resetQuery: switchedFolder)
		updateAppearance()
		isHidden = false
		needsLayout = true
		layoutSubtreeIfNeeded()

		if wasHidden || wasDismissing {
			if shouldRunTransitionAnimations(animated: animated), let layer = panel.layer {
				let fromTransform = wasDismissing ? capturedTransform : CATransform3DMakeScale(Self.popInScale, Self.popInScale, 1.0)
				let fromOpacity: Float = wasDismissing ? capturedOpacity : 0.0
				let timing = CAMediaTimingFunction(controlPoints: 0.22, 0.85, 0.36, 1.0)

				removePanelAnimations()
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				layer.transform = CATransform3DIdentity
				layer.opacity = 1.0
				CATransaction.commit()

				let scaleAnim = CABasicAnimation(keyPath: "transform")
				scaleAnim.fromValue = NSValue(caTransform3D: fromTransform)
				scaleAnim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
				scaleAnim.duration = Self.popInDuration
				scaleAnim.timingFunction = timing
				scaleAnim.isRemovedOnCompletion = true

				let opacityAnim = CABasicAnimation(keyPath: "opacity")
				opacityAnim.fromValue = fromOpacity
				opacityAnim.toValue = Float(1.0)
				opacityAnim.duration = Self.popInDuration
				opacityAnim.timingFunction = timing
				opacityAnim.isRemovedOnCompletion = true

				layer.add(scaleAnim, forKey: Self.popInScaleAnimationKey)
				layer.add(opacityAnim, forKey: Self.popInOpacityAnimationKey)
			} else if let layer = panel.layer {
				removePanelAnimations()
				CATransaction.begin()
				CATransaction.setDisableActions(true)
				layer.transform = CATransform3DIdentity
				layer.opacity = 1.0
				CATransaction.commit()
			}
		}

		installOutsideClickMonitor()
		scheduleAutoFocusSearchField()
		scheduleConfigureNativeScroller()
	}

	private func configureNativeScrollerIfPresent(flashIfScrollable: Bool) {
		guard let hosting = content,
		      let scrollView = Self.findScrollView(in: hosting) else { return }
		Self.enforceOverlayScroller(on: scrollView)
		if flashIfScrollable && previewModel.filteredTabs.count > 6 {
			scrollView.flashScrollers()
		}
	}

	fileprivate static func enforceOverlayScroller(on scrollView: NSScrollView) {
		if scrollView.scrollerStyle != .overlay {
			scrollView.scrollerStyle = .overlay
		}
		if !scrollView.hasVerticalScroller {
			scrollView.hasVerticalScroller = true
		}
		if !scrollView.autohidesScrollers {
			scrollView.autohidesScrollers = true
		}
		scrollView.tile()
		if let docView = scrollView.documentView,
		   abs(docView.frame.width - scrollView.contentView.bounds.width) > 0.5 {
			var docFrame = docView.frame
			docFrame.size.width = scrollView.contentView.bounds.width
			docView.frame = docFrame
		}
		scrollView.verticalScroller?.wantsLayer = true
		scrollView.verticalScroller?.needsDisplay = true
	}

	private func scheduleConfigureNativeScroller() {
		configureNativeScrollerIfPresent(flashIfScrollable: false)
		let expectedToken = previewModel.presentationToken
		DispatchQueue.main.async { [weak self] in
			guard let self,
			      self.isEffectivelyVisible,
			      self.previewModel.presentationToken == expectedToken else { return }
			self.configureNativeScrollerIfPresent(flashIfScrollable: true)
		}
	}

	private static func findScrollView(in view: NSView) -> NSScrollView? {
		if let scrollView = view as? NSScrollView {
			return scrollView
		}
		for subview in view.subviews {
			if let found = findScrollView(in: subview) {
				return found
			}
		}
		return nil
	}

	@discardableResult
	func focusSearchFieldIfPossible() -> Bool {
		guard isEffectivelyVisible, let window, let field = searchField, !field.isHiddenOrHasHiddenAncestor else {
			return false
		}
		let alreadyFocused = (window.firstResponder === field) || (window.firstResponder === field.currentEditor())
		isAutoFocusingSearchField = true
		defer { isAutoFocusingSearchField = false }
		if !alreadyFocused {
			capturePreviousFirstResponder(window.firstResponder)
			_ = window.makeFirstResponder(field)
		}
		if let editor = field.currentEditor() as? NSTextView {
			OmnibarFieldEditor.configureFieldEditor(editor, for: field)
			editor.insertionPointColor = .controlAccentColor
		}
		let focusedNow = (window.firstResponder === field) || (window.firstResponder === field.currentEditor())
		if focusedNow {
			handleSearchFocusChanged(true)
		}
		return focusedNow
	}

	private func scheduleAutoFocusSearchField() {
		let expectedToken = previewModel.presentationToken
		if focusSearchFieldIfPossible() {
			return
		}
		DispatchQueue.main.async { [weak self] in
			guard let self,
			      self.isEffectivelyVisible,
			      self.previewModel.presentationToken == expectedToken else { return }
			_ = self.focusSearchFieldIfPossible()
		}
	}

	func hide(restoreFocus: Bool = false, animated: Bool = true) {
		guard !isHidden else { return }
		if isDismissing {
			if !animated {
				completeImmediateHide()
			}
			return
		}

		let hadFocus: Bool = {
			if isSearchFieldFocused { return true }
			guard let window, let firstResponder = window.firstResponder as? NSView else {
				return false
			}
			if let field = searchField, firstResponder === field {
				return true
			}
			return firstResponder.isDescendant(of: panelContent)
		}()
		isSearchFieldFocused = false
		onSearchFocusChanged?(false)
		setSearchPinned(false)
		let responderToRestore = previousFirstResponder
		previousFirstResponder = nil
		if hadFocus {
			if restoreFocus {
				var restoredTextControl = false
				if let window {
					if let responderView = responderToRestore as? NSView,
					   responderView.window === window,
					   !responderView.isDescendant(of: panelContent) {
						window.makeFirstResponder(responderView)
						restoredTextControl = (responderView is NSTextField) || (responderView is NSTextView)
					} else {
						window.makeFirstResponder(nil)
					}
				}
				if !restoredTextControl {
					onDidDismissWithFocus?()
				}
			} else {
				window?.makeFirstResponder(nil)
			}
		}

		bridgeApexInWindow = nil
		removeOutsideClickMonitor()
		animationGeneration &+= 1
		let generation = animationGeneration

		if shouldRunTransitionAnimations(animated: animated), let layer = panel.layer {
			isDismissing = true
			let currentTransform = layer.presentation()?.transform ?? layer.transform
			let currentOpacity = layer.presentation()?.opacity ?? layer.opacity
			let targetTransform = CATransform3DMakeScale(Self.popInScale, Self.popInScale, 1.0)
			let timing = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)

			removePanelAnimations()
			CATransaction.begin()
			CATransaction.setCompletionBlock { [weak self] in
				guard let self,
				      self.animationGeneration == generation,
				      self.isDismissing else { return }
				self.completeImmediateHide()
			}

			CATransaction.begin()
			CATransaction.setDisableActions(true)
			layer.transform = targetTransform
			layer.opacity = 0.0
			CATransaction.commit()

			let scaleAnim = CABasicAnimation(keyPath: "transform")
			scaleAnim.fromValue = NSValue(caTransform3D: currentTransform)
			scaleAnim.toValue = NSValue(caTransform3D: targetTransform)
			scaleAnim.duration = Self.dismissDuration
			scaleAnim.timingFunction = timing
			scaleAnim.isRemovedOnCompletion = true

			let opacityAnim = CABasicAnimation(keyPath: "opacity")
			opacityAnim.fromValue = currentOpacity
			opacityAnim.toValue = Float(0.0)
			opacityAnim.duration = Self.dismissDuration
			opacityAnim.timingFunction = timing
			opacityAnim.isRemovedOnCompletion = true

			layer.add(scaleAnim, forKey: Self.dismissScaleAnimationKey)
			layer.add(opacityAnim, forKey: Self.dismissOpacityAnimationKey)
			CATransaction.commit()
		} else {
			completeImmediateHide()
		}
	}

	private func completeImmediateHide() {
		isDismissing = false
		isHidden = true
		removePanelAnimations()
		if let layer = panel.layer {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			layer.transform = CATransform3DIdentity
			layer.opacity = 1.0
			CATransaction.commit()
		}
		previewModel.folderID = nil
		previewModel.query = ""
		previewModel.hoveredRowID = nil
	}

	private func removePanelAnimations() {
		panel.layer?.removeAnimation(forKey: Self.popInScaleAnimationKey)
		panel.layer?.removeAnimation(forKey: Self.popInOpacityAnimationKey)
		panel.layer?.removeAnimation(forKey: Self.dismissScaleAnimationKey)
		panel.layer?.removeAnimation(forKey: Self.dismissOpacityAnimationKey)
	}

	func updateBridgeApex(_ pointInWindow: NSPoint?) {
		bridgeApexInWindow = pointInWindow
	}

	func isPointInExtendedTrackingRect(_ windowPoint: NSPoint) -> Bool {
		guard isEffectivelyVisible else { return false }
		let local = convert(windowPoint, from: nil)
		let extended = NSRect(
			x: panelFrame.minX - Self.trackingBridgeLeftInset,
			y: panelFrame.minY,
			width: panelFrame.width + Self.trackingBridgeLeftInset,
			height: panelFrame.height
		)
		return extended.contains(local)
	}

	func isPointInHoverBridge(windowPoint: NSPoint, apexInWindow: NSPoint? = nil) -> Bool {
		guard isEffectivelyVisible else { return false }
		let local = convert(windowPoint, from: nil)
		if panelFrame.insetBy(dx: -8, dy: -8).contains(local) {
			return true
		}
		let resolvedApex: NSPoint
		if let customApex = apexInWindow ?? bridgeApexInWindow {
			let apexLocal = convert(customApex, from: nil)
			resolvedApex = NSPoint(
				x: min(panelFrame.minX - 8, max(0, apexLocal.x)),
				y: apexLocal.y
			)
		} else {
			let apexY = bounds.height - anchorMidYFromTop
			resolvedApex = NSPoint(x: max(0, min(anchorX - 160, 16)), y: apexY)
		}
		let cardTopLeft = NSPoint(x: panelFrame.minX, y: panelFrame.maxY)
		let cardBottomLeft = NSPoint(x: panelFrame.minX, y: panelFrame.minY)
		return FolderHoverBridgeGeometry.isPointInBridgeTriangle(
			point: local,
			apex: resolvedApex,
			cardTopLeft: cardTopLeft,
			cardBottomLeft: cardBottomLeft
		)
	}

	func containsWindowPoint(_ pointInWindow: NSPoint) -> Bool {
		guard isEffectivelyVisible else { return false }
		let local = convert(pointInWindow, from: nil)
		if panelFrame.insetBy(dx: -6, dy: -6).contains(local) {
			return true
		}
		guard local.x >= max(0, panelFrame.minX - Self.trackingBridgeLeftInset) else { return false }
		return isPointInExtendedTrackingRect(pointInWindow)
	}

	private func capturePreviousFirstResponder(_ candidate: NSResponder?) {
		guard let candidate, candidate !== window else { return }
		let resolved: NSResponder
		if let textView = candidate as? NSTextView,
		   textView.isFieldEditor,
		   let delegateView = textView.delegate as? NSView {
			resolved = delegateView
		} else {
			resolved = candidate
		}
		if let view = resolved as? NSView, view.isDescendant(of: panelContent) {
			return
		}
		previousFirstResponder = resolved
	}

	private func handleSearchFocusChanged(_ focused: Bool) {
		if focused {
			capturePreviousFirstResponder(window?.firstResponder)
			if !isAutoFocusingSearchField {
				setSearchPinned(true)
			}
		} else {
			setSearchPinned(false)
		}
		if isSearchFieldFocused != focused {
			isSearchFieldFocused = focused
			onSearchFocusChanged?(focused)
		}
	}

	private func setSearchPinned(_ pinned: Bool) {
		guard isSearchPinned != pinned else { return }
		isSearchPinned = pinned
		onSearchPinChanged?(pinned)
	}

	override func layout() {
		super.layout()
		guard !isHidden else { return }
		let itemCount = previewModel.filteredTabs.count
		let listHeight: CGFloat
		if itemCount == 0 {
			listHeight = 64
		} else {
			let rowsHeight = CGFloat(itemCount) * Self.rowHeight + CGFloat(max(0, itemCount - 1)) * Self.rowSpacing
			let naturalListHeight = rowsHeight + Self.listOuterPadding * 2
			listHeight = min(Self.maxListHeight, naturalListHeight)
		}
		let margin = Self.windowVerticalClampMargin
		let maxAllowedHeight = max(112, bounds.height - margin * 2)
		let cardHeight = min(min(Self.maxCardHeight, Self.searchBarHeight + listHeight), maxAllowedHeight)
		let cardWidth = min(Self.cardWidth, max(200, bounds.width - 12))

		let x = min(max(8, anchorX), max(8, bounds.width - cardWidth - 12))
		let preferredTopFromTop = anchorMidYFromTop - cardHeight * 0.5
		let maxTopFromTop = max(margin, bounds.height - cardHeight - margin)
		let clampedTopFromTop = min(max(margin, preferredTopFromTop), maxTopFromTop)
		let y = max(margin, bounds.height - clampedTopFromTop - cardHeight)

		let nextPanelFrame = NSRect(x: x.rounded(), y: y.rounded(), width: cardWidth.rounded(), height: cardHeight.rounded())
		panelFrame = nextPanelFrame

		let folderCenterYInOverlay = bounds.height - anchorMidYFromTop
		let rawAnchorY = (folderCenterYInOverlay - nextPanelFrame.minY) / max(1, nextPanelFrame.height)
		let clampedAnchorY = min(max(rawAnchorY, 0.08), 0.92)
		panelAnchorNormalizedY = clampedAnchorY

		if panel.frame != nextPanelFrame {
			panel.frame = nextPanelFrame
		}
		let panelBounds = CGRect(origin: .zero, size: nextPanelFrame.size)
		if panelContent.frame != panelBounds {
			panelContent.frame = panelBounds
		}
		if let content, content.frame != panelContent.bounds {
			content.frame = panelContent.bounds
		}
		content?.layoutSubtreeIfNeeded()

		if let layer = panel.layer {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			let targetAnchor = CGPoint(x: 0.0, y: clampedAnchorY)
			if layer.anchorPoint != targetAnchor {
				layer.anchorPoint = targetAnchor
			}
			layer.bounds = panelBounds
			layer.position = CGPoint(
				x: nextPanelFrame.minX + targetAnchor.x * nextPanelFrame.width,
				y: nextPanelFrame.minY + targetAnchor.y * nextPanelFrame.height
			)
			layer.shadowPath = CGPath(
				roundedRect: panelBounds,
				cornerWidth: Self.cardRadius,
				cornerHeight: Self.cardRadius,
				transform: nil
			)
			CATransaction.commit()
		}

		updateBorderLayers()
		updatePanelTracking()
		configureNativeScrollerIfPresent(flashIfScrollable: false)
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		updatePanelTracking()
	}

	private func updatePanelTracking() {
		if let panelTracking {
			panel.removeTrackingArea(panelTracking)
			self.panelTracking = nil
		}
		let panelBounds = CGRect(origin: .zero, size: panelFrame.size)
		guard panelBounds.width > 0, panelBounds.height > 0 else { return }
		// Original Arc's PreviewView expands its NSTrackingArea 40 pt to the left (without
		// .inVisibleRect so AppKit honors the expanded rect) to bridge the sidebar-to-card seam.
		let trackingRect = NSRect(
			x: panelBounds.minX - Self.trackingBridgeLeftInset,
			y: panelBounds.minY,
			width: panelBounds.width + Self.trackingBridgeLeftInset,
			height: panelBounds.height
		)
		let area = NSTrackingArea(
			rect: trackingRect,
			options: [.mouseEnteredAndExited, .activeInKeyWindow],
			owner: self,
			userInfo: nil
		)
		panel.addTrackingArea(area)
		panelTracking = area
	}

	override func mouseEntered(with event: NSEvent) {
		guard isEffectivelyVisible else { return }
		onHoverChanged?(true)
	}

	override func mouseExited(with event: NSEvent) {
		onHoverChanged?(false)
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard isEffectivelyVisible else { return nil }
		let local = convert(point, from: superview)
		guard panelFrame.contains(local) else { return nil }
		return super.hitTest(point)
	}

	private func installOutsideClickMonitor() {
		guard outsideClickMonitor == nil else { return }
		outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
			guard let self, self.isEffectivelyVisible, event.window === self.window else { return event }
			let local = self.convert(event.locationInWindow, from: nil)
			if !self.panelFrame.contains(local) {
				self.onRequestDismiss?(false)
			}
			return event
		}
	}

	private func removeOutsideClickMonitor() {
		if let outsideClickMonitor {
			NSEvent.removeMonitor(outsideClickMonitor)
			self.outsideClickMonitor = nil
		}
	}
}

private struct SidebarFolderPreviewCardView: View {
	@ObservedObject var model: SidebarFolderPreviewModel

	private var palette: FolderPreviewPalette { model.palette }

	var body: some View {
		VStack(spacing: 0) {
			VStack(spacing: 0) {
				HStack(alignment: .center, spacing: 9) {
					Image(systemName: "magnifyingglass")
						.font(.system(size: 12, weight: .heavy))
						.foregroundColor(Color(nsColor: palette.searchIcon))
						.padding(.leading, 5)

					FolderPreviewSearchField(
						text: $model.query,
						placeholder: "Search \(model.folderTitle)...",
						textColor: palette.primaryText,
						placeholderColor: palette.searchPlaceholder,
						onMoveSelection: { delta in
							model.onSearchUserInteracted?()
							model.moveSelection(by: delta)
						},
						onSubmit: { model.submitSelection() },
						onCancel: { model.onDismiss?(true) },
						onWillFocus: { responder in model.onWillFocusSearch?(responder) },
						onFocusChanged: { focused in model.onSearchFocusChanged?(focused) },
						onUserInteracted: { model.onSearchUserInteracted?() },
						onFieldReady: { field in model.onFieldReady?(field) }
					)
					.frame(height: 18)

					if !model.query.isEmpty {
						Button {
							model.query = ""
							model.selectedIndex = 0
						} label: {
							Image(systemName: "xmark.circle.fill")
								.font(.system(size: 12))
								.foregroundColor(Color(nsColor: palette.timestampText))
						}
						.buttonStyle(.plain)
						.focusable(false)
						.accessibilityLabel(Text("Clear Search"))
					}
				}
				.padding(.horizontal, 8)
				.frame(maxWidth: .infinity, maxHeight: .infinity)

				Rectangle()
					.fill(Color(nsColor: palette.divider))
					.frame(height: 1)
			}
			.frame(height: SidebarFolderPreviewOverlayView.searchBarHeight)

			let rows = model.filteredTabs
			if rows.isEmpty {
				VStack(spacing: 4) {
					Text(model.tabs.isEmpty ? "Empty Folder" : "No tabs matching that search")
						.font(.system(size: 12.5))
						.foregroundColor(Color(nsColor: palette.timestampText))
						.multilineTextAlignment(.center)
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.padding(.vertical, 16)
			} else {
				ScrollViewReader { proxy in
					ScrollView(.vertical, showsIndicators: false) {
						LazyVStack(alignment: .leading, spacing: SidebarFolderPreviewOverlayView.rowSpacing) {
							ForEach(Array(rows.enumerated()), id: \.element.id) { index, tab in
								FolderPreviewTabRowView(
									tab: tab,
									isFirst: index == 0,
									isLast: index == rows.count - 1,
									isSelected: index == model.selectedIndex,
									isHovered: model.hoveredRowID == tab.id,
									palette: palette,
									onHover: { inside in
										if inside {
											model.hoveredRowID = tab.id
										} else if model.hoveredRowID == tab.id {
											model.hoveredRowID = nil
										}
									},
									onSelect: {
										model.onSelectTab?(tab.id)
									}
								)
								.id(tab.id)
							}
						}
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(SidebarFolderPreviewOverlayView.listOuterPadding)
						.background(FolderPreviewOverlayScrollerEnforcer(shouldFlash: rows.count > 6, presentationToken: model.presentationToken))
					}
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.onValueChange(of: model.keyboardSelectionToken) { _ in
						let idx = model.selectedIndex
						if rows.indices.contains(idx) {
							proxy.scrollTo(rows[idx].id)
						}
					}
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.onValueChange(of: model.query) { _ in
			model.selectedIndex = 0
		}
	}
}

private struct FolderPreviewTabRowView: View {
	let tab: SidebarTreeNode
	let isFirst: Bool
	let isLast: Bool
	let isSelected: Bool
	let isHovered: Bool
	let palette: FolderPreviewPalette
	let onHover: (Bool) -> Void
	let onSelect: () -> Void

	private var ageText: String {
		SidebarFolderPreviewLogic.relativeAgeText(for: tab.lastActiveAt ?? tab.createdAt)
	}

	private var cornerShape: UnevenRoundedRectangle {
		let topRadius: CGFloat = isFirst ? 8.0 : 4.0
		let bottomRadius: CGFloat = isLast ? 8.0 : 4.0
		return UnevenRoundedRectangle(
			cornerRadii: RectangleCornerRadii(
				topLeading: topRadius,
				bottomLeading: bottomRadius,
				bottomTrailing: bottomRadius,
				topTrailing: topRadius
			),
			style: .continuous
		)
	}

	private var fillColor: Color {
		if isSelected && isHovered {
			return Color(nsColor: palette.rowHoverAndSelectedFill)
		}
		if isSelected || isHovered {
			return Color(nsColor: palette.rowHoverOrSelectedFill)
		}
		return .clear
	}

	var body: some View {
		Button(action: onSelect) {
			HStack(alignment: .center, spacing: 8) {
				if let customIcon = tab.iconName, !customIcon.isEmpty {
					SidebarSpaceIconView(
						iconName: customIcon,
						size: 13,
						weight: .medium,
						color: Color(nsColor: palette.faviconTint)
					)
					.frame(width: 16, height: 16)
				} else if let image = tab.favicon {
					let adaptMonochrome = FavoriteFaviconColorAnalyzer
						.monochromeTone(for: image)
						.needsTemplateAdaptation(isDarkSurface: palette.isDark)
					if adaptMonochrome {
						Image(nsImage: image)
							.renderingMode(.template)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.foregroundColor(Color(nsColor: palette.primaryText))
							.frame(width: 16, height: 16, alignment: .center)
							.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
					} else {
						Image(nsImage: image)
							.renderingMode(.original)
							.resizable()
							.interpolation(.high)
							.scaledToFit()
							.frame(width: 16, height: 16, alignment: .center)
							.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
					}
				} else {
					Image(systemName: "globe")
						.font(.system(size: 13, weight: .regular))
						.foregroundColor(Color(nsColor: palette.faviconTint))
						.frame(width: 16, height: 16)
				}

				VStack(alignment: .leading, spacing: 0) {
					Text(tab.title.isEmpty ? (tab.urlString ?? "Tab") : tab.title)
						.font(.system(size: 13, weight: .regular))
						.foregroundColor(Color(nsColor: palette.primaryText))
						.lineLimit(1)
						.truncationMode(.tail)

					Text(ageText)
						.font(.system(size: 11, weight: .regular))
						.foregroundColor(Color(nsColor: palette.timestampText))
						.lineLimit(1)
						.padding(.top, 3)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.padding(.top, 5)
			.padding(.bottom, 7)
			.padding(.horizontal, 8)
			.frame(
				maxWidth: .infinity,
				minHeight: SidebarFolderPreviewOverlayView.rowHeight,
				maxHeight: SidebarFolderPreviewOverlayView.rowHeight,
				alignment: .leading
			)
			.background(cornerShape.fill(fillColor))
			.contentShape(cornerShape)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { onHover($0) }
	}
}

private struct FolderPreviewOverlayScrollerEnforcer: NSViewRepresentable {
	let shouldFlash: Bool
	let presentationToken: Int

	func makeNSView(context: Context) -> EnforcerView {
		let view = EnforcerView(frame: .zero)
		view.shouldFlash = shouldFlash
		view.lastToken = presentationToken
		return view
	}

	func updateNSView(_ nsView: EnforcerView, context: Context) {
		let tokenChanged = nsView.lastToken != presentationToken
		nsView.shouldFlash = shouldFlash
		nsView.lastToken = presentationToken
		nsView.enforceOverlayScroller(flash: shouldFlash && tokenChanged)
	}

	final class EnforcerView: NSView {
		var shouldFlash = false
		var lastToken = -1
		private var didFlashForToken = -1
		private var scrollerStyleObservation: NSKeyValueObservation?
		private weak var observedScrollView: NSScrollView?

		override func hitTest(_ point: NSPoint) -> NSView? { nil }

		deinit {
			scrollerStyleObservation?.invalidate()
		}

		override func viewDidMoveToSuperview() {
			super.viewDidMoveToSuperview()
			enforceOverlayScroller(flash: shouldFlash && didFlashForToken != lastToken)
		}

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			let needsFlash = shouldFlash && didFlashForToken != lastToken
			enforceOverlayScroller(flash: needsFlash)
			if window != nil {
				DispatchQueue.main.async { [weak self] in
					guard let self else { return }
					self.enforceOverlayScroller(flash: self.shouldFlash && self.didFlashForToken != self.lastToken)
				}
			} else {
				scrollerStyleObservation?.invalidate()
				scrollerStyleObservation = nil
				observedScrollView = nil
			}
		}

		override func layout() {
			super.layout()
			enforceOverlayScroller(flash: false)
		}

		override func viewWillDraw() {
			super.viewWillDraw()
			enforceOverlayScroller(flash: false)
		}

		func enforceOverlayScroller(flash: Bool) {
			var cursor = superview
			var foundScrollView: NSScrollView?
			while let view = cursor {
				if let sv = view as? NSScrollView {
					foundScrollView = sv
					break
				}
				cursor = view.superview
			}
			guard let scrollView = foundScrollView ?? enclosingScrollView else { return }
			if observedScrollView !== scrollView {
				scrollerStyleObservation?.invalidate()
				observedScrollView = scrollView
				scrollerStyleObservation = scrollView.observe(\.scrollerStyle, options: [.new]) { sv, _ in
					if sv.scrollerStyle != .overlay {
						SidebarFolderPreviewOverlayView.enforceOverlayScroller(on: sv)
					}
				}
			}
			SidebarFolderPreviewOverlayView.enforceOverlayScroller(on: scrollView)
			if flash {
				didFlashForToken = lastToken
				scrollView.flashScrollers()
			}
		}
	}
}

private final class FolderPreviewSearchTextField: OmnibarNSTextField {
	var onUserMouseDown: (() -> Void)?

	override func mouseDown(with event: NSEvent) {
		onUserMouseDown?()
		super.mouseDown(with: event)
	}
}

private struct FolderPreviewSearchField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	let textColor: NSColor
	let placeholderColor: NSColor
	let onMoveSelection: (Int) -> Void
	let onSubmit: () -> Void
	let onCancel: () -> Void
	let onWillFocus: (NSResponder?) -> Void
	let onFocusChanged: (Bool) -> Void
	let onUserInteracted: () -> Void
	let onFieldReady: (NSTextField) -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(parent: self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = FolderPreviewSearchTextField()
		let font = NSFont.systemFont(ofSize: DesignTokens.Typography.folderPreviewSearchSize, weight: .regular)
		OmnibarFieldEditor.configureTextField(
			field,
			bordered: false,
			font: font,
			textColor: textColor,
			placeholder: placeholder
		)
		field.delegate = context.coordinator
		field.onWillFocus = { responder in
			context.coordinator.parent.onWillFocus(responder)
		}
		field.onDidBecomeFirstResponder = { _ in
			context.coordinator.parent.onFocusChanged(true)
		}
		field.onUserMouseDown = {
			context.coordinator.parent.onUserInteracted()
		}
		updateField(field)
		onFieldReady(field)
		return field
	}

	func updateNSView(_ nsView: NSTextField, context: Context) {
		context.coordinator.parent = self
		if let custom = nsView as? FolderPreviewSearchTextField {
			custom.onWillFocus = { responder in
				context.coordinator.parent.onWillFocus(responder)
			}
			custom.onDidBecomeFirstResponder = { _ in
				context.coordinator.parent.onFocusChanged(true)
			}
			custom.onUserMouseDown = {
				context.coordinator.parent.onUserInteracted()
			}
		}
		OmnibarFieldEditor.syncPlainText(text, into: nsView)
		if let editor = nsView.currentEditor() as? NSTextView {
			OmnibarFieldEditor.configureFieldEditor(editor, for: nsView)
			editor.insertionPointColor = .controlAccentColor
		}
		updateField(nsView)
	}

	private func updateField(_ field: NSTextField) {
		let font = NSFont.systemFont(ofSize: DesignTokens.Typography.folderPreviewSearchSize, weight: .regular)
		let attributed = NSAttributedString(
			string: placeholder,
			attributes: [
				.font: font,
				.foregroundColor: placeholderColor,
			]
		)
		if field.placeholderAttributedString != attributed {
			field.placeholderAttributedString = attributed
		}
		if field.textColor != textColor {
			field.textColor = textColor
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: FolderPreviewSearchField

		init(parent: FolderPreviewSearchField) {
			self.parent = parent
		}

		func controlTextDidBeginEditing(_ obj: Notification) {
			if let field = obj.object as? NSTextField,
			   let editor = field.currentEditor() as? NSTextView {
				OmnibarFieldEditor.configureFieldEditor(editor, for: field)
				editor.insertionPointColor = .controlAccentColor
			}
			parent.onFocusChanged(true)
		}

		func controlTextDidEndEditing(_ obj: Notification) {
			parent.onFocusChanged(false)
		}

		func controlTextDidChange(_ obj: Notification) {
			guard let field = obj.object as? NSTextField else { return }
			if IMECompositionGuard.hasActiveMarkedText(in: field) {
				return
			}
			parent.onUserInteracted()
			parent.text = field.stringValue
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
			if textView.hasMarkedText() {
				return false
			}
			if commandSelector == #selector(NSResponder.moveDown(_:)) {
				parent.onMoveSelection(1)
				return true
			}
			if commandSelector == #selector(NSResponder.moveUp(_:)) {
				parent.onMoveSelection(-1)
				return true
			}
			if commandSelector == #selector(NSResponder.insertNewline(_:)) {
				parent.onSubmit()
				return true
			}
			if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
				parent.onCancel()
				return true
			}
			return false
		}
	}
}
