import AppKit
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
	@Published var keyboardSelectionToken: Int = 0
	@Published var colors: BrowserColors = BrowserColors(isDark: false)
	@Published var presentationToken: Int = 0

	var onSelectTab: ((UUID) -> Void)?
	var onDismiss: ((Bool) -> Void)?
	var onFieldReady: ((NSTextField) -> Void)?
	var onWillFocusSearch: ((NSResponder?) -> Void)?
	var onSearchFocusChanged: ((Bool) -> Void)?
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
	static let searchBarHeight: CGFloat = DesignTokens.Overlay.folderPreviewSearchBarHeight
	static let rowHeight: CGFloat = DesignTokens.Overlay.folderPreviewRowHeight
	static let maxCardHeight: CGFloat = DesignTokens.Overlay.folderPreviewMaxCardHeight

	let previewModel = SidebarFolderPreviewModel()
	var onHoverChanged: ((Bool) -> Void)?
	var onSelectTab: ((UUID) -> Void)?
	var onRequestDismiss: ((Bool) -> Void)?
	var onSearchFocusChanged: ((Bool) -> Void)?
	var onDidDismissWithFocus: (() -> Void)?

	private let panel = NSView()
	private let panelContent = NSView()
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
	private var activeTheme: SpaceTheme = .default
	private(set) var isSearchFieldFocused = false
	private(set) var panelFrame: NSRect = .zero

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
		addSubview(panel)

		panelContent.wantsLayer = true
		panelContent.layer?.masksToBounds = true
		panelContent.layer?.cornerRadius = Self.cardRadius
		panelContent.layer?.cornerCurve = .continuous
		panelContent.layer?.borderWidth = 0.5
		panel.addSubview(panelContent)

		previewModel.onSelectTab = { [weak self] tabID in
			self?.onSelectTab?(tabID)
		}
		previewModel.onDismiss = { [weak self] restoreFocus in
			self?.onRequestDismiss?(restoreFocus)
		}
		previewModel.onFieldReady = { [weak self] field in
			guard let self else { return }
			self.searchField = field
			if !self.isHidden && !self.isSearchFieldFocused {
				self.focusSearchFieldIfPossible()
			}
		}
		previewModel.onWillFocusSearch = { [weak self] responder in
			self?.capturePreviousFirstResponder(responder)
		}
		previewModel.onSearchFocusChanged = { [weak self] focused in
			self?.handleSearchFocusChanged(focused)
		}
		previewModel.onContentSizeChanged = { [weak self] in
			guard let self, !self.isHidden else { return }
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
		} else {
			removeLifecycleObservers()
		}
	}

	private func installLifecycleObservers(for window: NSWindow) {
		removeLifecycleObservers()
		windowResignKeyObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didResignKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			guard let self, !self.isHidden else { return }
			if let onRequestDismiss = self.onRequestDismiss {
				onRequestDismiss(false)
			} else {
				self.hide(restoreFocus: false)
			}
		}
		appResignActiveObserver = NotificationCenter.default.addObserver(
			forName: NSApplication.didResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			guard let self, !self.isHidden else { return }
			if let onRequestDismiss = self.onRequestDismiss {
				onRequestDismiss(false)
			} else {
				self.hide(restoreFocus: false)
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

	private func updateAppearance() {
		let usesDarkSurface = BrowserAppearance.chromeUsesDarkAppearance(
			for: activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		let colors = BrowserColors(isDark: usesDarkSurface)
		previewModel.colors = colors
		panelContent.appearance = NSAppearance(named: usesDarkSurface ? .darkAqua : .aqua)
		panelContent.layer?.backgroundColor = colors.popoverBackground.cgColor
		panelContent.layer?.borderColor = colors.popoverBorder.cgColor
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = colors.isDark ? 0.45 : 0.16
		panel.layer?.shadowRadius = 18
		panel.layer?.shadowOffset = CGSize(width: 0, height: -6)
	}

	func applyTheme(_ theme: SpaceTheme) {
		activeTheme = theme
		updateAppearance()
	}

	func present(folder: SidebarTreeNode, theme: SpaceTheme = .default, sidebarRightX: CGFloat, rowMidYFromTop: CGFloat) {
		ensureContentHosted()
		let wasHidden = isHidden
		let switchedFolder = wasHidden || previewModel.folderID != folder.id
		if wasHidden {
			capturePreviousFirstResponder(window?.firstResponder)
		}
		activeTheme = theme
		anchorX = sidebarRightX + 6
		anchorMidYFromTop = rowMidYFromTop
		previewModel.update(folder: folder, resetQuery: switchedFolder)
		updateAppearance()
		isHidden = false
		needsLayout = true
		layoutSubtreeIfNeeded()
		installOutsideClickMonitor()
		scheduleAutoFocusSearchField()
	}

	@discardableResult
	func focusSearchFieldIfPossible() -> Bool {
		guard !isHidden, let window, let field = searchField, !field.isHiddenOrHasHiddenAncestor else {
			return false
		}
		let alreadyFocused = (window.firstResponder === field) || (window.firstResponder === field.currentEditor())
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
			      !self.isHidden,
			      self.previewModel.presentationToken == expectedToken else { return }
			_ = self.focusSearchFieldIfPossible()
		}
	}

	func hide(restoreFocus: Bool = false) {
		guard !isHidden else { return }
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
		isHidden = true
		bridgeApexInWindow = nil
		previewModel.folderID = nil
		previewModel.query = ""
		removeOutsideClickMonitor()
	}

	func updateBridgeApex(_ pointInWindow: NSPoint?) {
		bridgeApexInWindow = pointInWindow
	}

	func isPointInHoverBridge(windowPoint: NSPoint, apexInWindow: NSPoint? = nil) -> Bool {
		guard !isHidden else { return false }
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
		guard !isHidden else { return false }
		let local = convert(pointInWindow, from: nil)
		if panelFrame.insetBy(dx: -8, dy: -8).contains(local) {
			return true
		}
		// Only treat points in the sidebar-to-card gap as auxiliary overlay hits so clicks/drags
		// on sidebar rows inside the diagonal bridge remain interactive.
		guard local.x >= max(0, anchorX - 24) else { return false }
		return isPointInHoverBridge(windowPoint: pointInWindow)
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
		}
		if isSearchFieldFocused != focused {
			isSearchFieldFocused = focused
			onSearchFocusChanged?(focused)
		}
	}

	override func layout() {
		super.layout()
		guard !isHidden else { return }
		let itemCount = previewModel.filteredTabs.count
		let listHeight: CGFloat = itemCount == 0
			? 64
			: min(Self.maxCardHeight - Self.searchBarHeight - 12, CGFloat(itemCount) * Self.rowHeight + 12)
		let cardHeight = min(max(110, Self.searchBarHeight + 1 + listHeight), max(110, bounds.height - 24))
		let cardWidth = min(Self.cardWidth, max(200, bounds.width - anchorX - 12))

		let x = min(max(8, anchorX), max(8, bounds.width - cardWidth - 12))
		let preferredTopFromTop = max(12, anchorMidYFromTop - 52)
		let clampedTopFromTop = min(preferredTopFromTop, max(12, bounds.height - cardHeight - 12))
		let y = max(12, bounds.height - clampedTopFromTop - cardHeight)

		panelFrame = NSRect(x: x.rounded(), y: y.rounded(), width: cardWidth.rounded(), height: cardHeight.rounded())
		panel.frame = panelFrame
		panelContent.frame = panel.bounds
		content?.frame = panelContent.bounds
		panel.layer?.shadowPath = CGPath(
			roundedRect: panel.bounds,
			cornerWidth: Self.cardRadius,
			cornerHeight: Self.cardRadius,
			transform: nil
		)
		updatePanelTracking()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		updatePanelTracking()
	}

	private func updatePanelTracking() {
		if let panelTracking {
			panel.removeTrackingArea(panelTracking)
		}
		let area = NSTrackingArea(
			rect: panel.bounds,
			options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
			owner: self
		)
		panel.addTrackingArea(area)
		panelTracking = area
	}

	override func mouseEntered(with event: NSEvent) {
		onHoverChanged?(true)
	}

	override func mouseExited(with event: NSEvent) {
		onHoverChanged?(false)
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden else { return nil }
		let local = convert(point, from: superview)
		guard panelFrame.contains(local) else { return nil }
		return super.hitTest(point)
	}

	private func installOutsideClickMonitor() {
		guard outsideClickMonitor == nil else { return }
		outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
			guard let self, !self.isHidden, event.window === self.window else { return event }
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

	private var colors: BrowserColors { model.colors }

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 8) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 13, weight: .medium))
					.foregroundColor(Color(nsColor: colors.secondaryText))

				FolderPreviewSearchField(
					text: $model.query,
					placeholder: "Search \(model.folderTitle)...",
					textColor: colors.text,
					onMoveSelection: { delta in model.moveSelection(by: delta) },
					onSubmit: { model.submitSelection() },
					onCancel: { model.onDismiss?(true) },
					onWillFocus: { responder in model.onWillFocusSearch?(responder) },
					onFocusChanged: { focused in model.onSearchFocusChanged?(focused) },
					onFieldReady: { field in model.onFieldReady?(field) }
				)
				.frame(height: 20)

				if !model.query.isEmpty {
					Button {
						model.query = ""
						model.selectedIndex = 0
					} label: {
						Image(systemName: "xmark.circle.fill")
							.font(.system(size: 12))
							.foregroundColor(Color(nsColor: colors.mutedText))
					}
					.buttonStyle(.plain)
					.focusable(false)
					.accessibilityLabel(Text("Clear Search"))
				}
			}
			.padding(.horizontal, 12)
			.frame(height: SidebarFolderPreviewOverlayView.searchBarHeight)

			Rectangle()
				.fill(Color(nsColor: colors.border).opacity(0.7))
				.frame(height: 1)

			let rows = model.filteredTabs
			if rows.isEmpty {
				VStack(spacing: 4) {
					Text(model.tabs.isEmpty ? "Empty Folder" : "No Matching Tabs")
						.font(.system(size: 12.5))
						.foregroundColor(Color(nsColor: colors.mutedText))
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.padding(.vertical, 16)
			} else {
				ScrollViewReader { proxy in
					ScrollView(.vertical) {
						LazyVStack(spacing: 2) {
							ForEach(Array(rows.enumerated()), id: \.element.id) { index, tab in
								FolderPreviewTabRowView(
									tab: tab,
									isSelected: index == model.selectedIndex,
									colors: colors,
									onHover: { inside in
										if inside {
											model.selectedIndex = index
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
						.padding(6)
						.arcOverlayScrollbars(isDark: colors.isDark)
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
	let isSelected: Bool
	let colors: BrowserColors
	let onHover: (Bool) -> Void
	let onSelect: () -> Void

	private var ageText: String {
		SidebarFolderPreviewLogic.relativeAgeText(for: tab.lastActiveAt ?? tab.createdAt)
	}

	var body: some View {
		Button(action: onSelect) {
			HStack(spacing: 10) {
				if let customIcon = tab.iconName, !customIcon.isEmpty {
					SidebarSpaceIconView(
						iconName: customIcon,
						size: 14,
						weight: .medium,
						color: Color(nsColor: colors.secondaryText)
					)
					.frame(width: 18, height: 18)
				} else {
					SidebarFavicon(image: tab.favicon, fallback: "globe", tint: colors.tabIcon)
						.frame(width: 18, height: 18)
				}

				VStack(alignment: .leading, spacing: 2) {
					Text(tab.title.isEmpty ? (tab.urlString ?? "Tab") : tab.title)
						.font(.system(size: 13, weight: .regular))
						.foregroundColor(Color(nsColor: colors.text))
						.lineLimit(1)
						.truncationMode(.tail)

					Text(ageText)
						.font(.system(size: 11.5, weight: .regular))
						.foregroundColor(Color(nsColor: colors.mutedText))
						.lineLimit(1)
				}

				Spacer(minLength: 0)
			}
			.padding(.horizontal, 8)
			.frame(maxWidth: .infinity, minHeight: SidebarFolderPreviewOverlayView.rowHeight, maxHeight: SidebarFolderPreviewOverlayView.rowHeight, alignment: .leading)
			.background(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.fill(isSelected ? Color(nsColor: colors.hover) : Color.clear)
			)
			.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { onHover($0) }
	}
}

private struct FolderPreviewSearchField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	let textColor: NSColor
	let onMoveSelection: (Int) -> Void
	let onSubmit: () -> Void
	let onCancel: () -> Void
	let onWillFocus: (NSResponder?) -> Void
	let onFocusChanged: (Bool) -> Void
	let onFieldReady: (NSTextField) -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(parent: self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = OmnibarNSTextField()
		OmnibarFieldEditor.configureTextField(
			field,
			bordered: false,
			font: .systemFont(ofSize: DesignTokens.Typography.folderPreviewSearchSize, weight: .regular),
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
		onFieldReady(field)
		return field
	}

	func updateNSView(_ nsView: NSTextField, context: Context) {
		context.coordinator.parent = self
		if let custom = nsView as? OmnibarNSTextField {
			custom.onWillFocus = { responder in
				context.coordinator.parent.onWillFocus(responder)
			}
			custom.onDidBecomeFirstResponder = { _ in
				context.coordinator.parent.onFocusChanged(true)
			}
		}
		OmnibarFieldEditor.syncPlainText(text, into: nsView)
		if let editor = nsView.currentEditor() as? NSTextView {
			OmnibarFieldEditor.configureFieldEditor(editor, for: nsView)
		}
		updateField(nsView)
	}

	private func updateField(_ field: NSTextField) {
		if field.placeholderString != placeholder {
			field.placeholderString = placeholder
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
