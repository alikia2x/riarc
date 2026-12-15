import AppKit
import SwiftUI

final class SidebarInlineURLBarView: NSView {
	weak var delegate: CommandBarDelegate?
	var onPresentationChanged: ((Bool) -> Void)?
	var onOutsideMouseDown: ((NSPoint) -> Void)?
	static let panelRadius: CGFloat = 12
	static let preferredWidth: CGFloat = 510
	let model: CommandBarViewModel
	private let content: NSHostingView<SidebarInlineURLBarContent>
	private let panel = NSView()
	let panelContent = NSView()
	private weak var inputField: NSTextField?
	private var anchorRect: NSRect?
	private(set) var panelFrame = NSRect.zero
	var selectedSuggestion: Int { model.snapshot.selected }
	var hasExplicitSelection: Bool { model.snapshot.explicitSelection }
	var queryText: String { model.text }

	override init(frame: NSRect) {
		let model = CommandBarViewModel()
		self.model = model
		content = NSHostingView(rootView: SidebarInlineURLBarContent(model: model))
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
		panelContent.layer?.cornerRadius = Self.panelRadius
		panelContent.layer?.cornerCurve = .continuous
		panelContent.layer?.borderWidth = 0.5
		panel.addSubview(panelContent)

		if #available(macOS 13.0, *) { content.sizingOptions = [] }
		if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
		panelContent.addSubview(content)
		model.onChange = { [weak self] value in self?.textChanged(value) }
		model.onSubmit = { [weak self] in
			guard let self else { return }
			delegate?.commandBarSubmit(self.model.text, newTab: self.model.newTab)
		}
		model.onDismiss = { [weak self] in self?.dismiss() }
		model.onFieldReady = { [weak self] field in self?.inputField = field }
		model.hasMarkedText = { [weak self] in (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false }
		updateAppearance()
	}

	override var isHidden: Bool {
		didSet {
			if isHidden { model.isPresented = false }
			if oldValue != isHidden {
				onPresentationChanged?(!isHidden)
			}
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func updateSuggestions(
		_ values: [CommandBarSuggestion],
		selectedIndex: Int = 0,
		preserveExplicitSelection: Bool = true
	) {
		model.update(values, selected: selectedIndex, preserveExplicitSelection: preserveExplicitSelection)
		syncListHeight()
		needsLayout = true
		layoutSubtreeIfNeeded()
	}

	func markSuggestionsPending() { model.markPending() }

	func setFavicon(_ image: NSImage?, for key: String) { model.setFavicon(image, for: key) }

	private func textChanged(_ value: String) {
		let text = value as NSString
		let editor = window?.firstResponder as? NSTextView
		let cursor = min(editor?.selectedRange().location ?? text.length, text.length)
		delegate?.commandBarChanged(value, cursorUTF8: text.substring(to: cursor).utf8.count)
	}

	func applyTheme(_ theme: SpaceTheme) {
		if model.activeTheme != theme {
			model.activeTheme = theme
		}
		updateAppearance()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: model.activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		let colors = BrowserColors(isDark: isDark)
		if model.colors.isDark != colors.isDark {
			model.colors = colors
		}
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if panelContent.appearance?.name != targetAppearance?.name {
			panelContent.appearance = targetAppearance
		}
		if content.appearance?.name != targetAppearance?.name {
			content.appearance = targetAppearance
		}
		panelContent.layer?.backgroundColor = colors.inlineURLSurface.cgColor
		panelContent.layer?.borderColor = colors.popoverBorder.cgColor
		panel.layer?.shadowColor = NSColor.black.cgColor
		panel.layer?.shadowOpacity = colors.commandShadowOpacity
		panel.layer?.shadowRadius = 24
		panel.layer?.shadowOffset = CGSize(width: 0, height: -10)
	}

	private func computedListHeight(for size: NSSize) -> CGFloat {
		let anchorTopY = min(size.height - 12, anchorRect?.maxY ?? max(48, size.height - 48))
		let inputHeight: CGFloat = 44
		return min(CGFloat(model.snapshot.suggestions.count) * 42, max(0, anchorTopY - inputHeight - 16))
	}

	private func syncListHeight() {
		let listHeight = computedListHeight(for: bounds.size)
		if model.listHeight != listHeight {
			model.listHeight = listHeight
		}
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		syncListHeight()
	}

	override func layout() {
		super.layout()
		let anchorX = max(8, (anchorRect?.minX ?? 16) - 6)
		let anchorTopY = min(bounds.height - 12, anchorRect?.maxY ?? max(48, bounds.height - 48))
		let width = min(Self.preferredWidth, max(240, bounds.width - anchorX - 16))
		let inputHeight: CGFloat = 44
		let listHeight = computedListHeight(for: bounds.size)
		let height = inputHeight + (model.snapshot.suggestions.isEmpty ? 0 : listHeight + 10)
		panelFrame = NSRect(x: anchorX, y: max(12, anchorTopY - height), width: width, height: height)
		panel.frame = panelFrame
		panelContent.frame = panel.bounds
		content.frame = panelContent.bounds
		panel.layer?.shadowPath = CGPath(
			roundedRect: panel.bounds,
			cornerWidth: Self.panelRadius,
			cornerHeight: Self.panelRadius,
			transform: nil
		)
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHidden else { return nil }
		if !panelFrame.contains(convert(point, from: superview)) { return self }
		return super.hitTest(point)
	}

	override func mouseDown(with event: NSEvent) {
		if !panelFrame.contains(convert(event.locationInWindow, from: nil)) {
			onOutsideMouseDown?(event.locationInWindow)
			dismiss()
		}
	}

	func show(
		value: String,
		favicon: NSImage? = nil,
		theme: SpaceTheme = .default,
		anchorRect: NSRect? = nil,
		newTab: Bool = false
	) {
		let wasHidden = isHidden
		self.anchorRect = anchorRect
		isHidden = false
		model.show(newTab: newTab, text: value, favicon: favicon, theme: theme)
		updateAppearance()
		syncListHeight()
		needsLayout = true
		layoutSubtreeIfNeeded()
		if wasHidden {
			animateEntrance()
		}
		focusInput(initialValue: value)
		delegate?.commandBarChanged(value, cursorUTF8: value.utf8.count)
	}

	private func animateEntrance() {
		guard let panelLayer = panel.layer else { return }
		guard ArcMotion.shouldAnimate(window: window) else {
			resetPanelLayer()
			return
		}
		let startTransform = ArcMotion.anchoredTransform(
			bounds: panel.bounds,
			currentAnchor: panelLayer.anchorPoint,
			visualAnchor: .topLeading,
			scale: 0.985,
			visualOffset: CGSize(width: 0, height: -4),
			isGeometryFlipped: panelLayer.isGeometryFlipped
		)
		CATransaction.begin()
		panelLayer.removeAnimation(forKey: "inlineURLTransform")
		panelLayer.removeAnimation(forKey: "inlineURLOpacity")
		panelLayer.transform = CATransform3DIdentity
		panelLayer.opacity = 1.0
		panelLayer.add(
			ArcMotion.springAnimation(
				keyPath: "transform",
				spec: ArcMotion.commandBarPopIn,
				fromValue: NSValue(caTransform3D: startTransform),
				toValue: NSValue(caTransform3D: CATransform3DIdentity)
			),
			forKey: "inlineURLTransform"
		)
		panelLayer.add(
			ArcMotion.basicAnimation(
				keyPath: "opacity",
				duration: 0.10,
				fromValue: Float(0.0),
				toValue: Float(1.0),
				timingFunction: ArcMotion.fadeInTimingFunction
			),
			forKey: "inlineURLOpacity"
		)
		CATransaction.commit()
	}

	private func resetPanelLayer() {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		panel.layer?.removeAnimation(forKey: "inlineURLTransform")
		panel.layer?.removeAnimation(forKey: "inlineURLOpacity")
		panel.layer?.transform = CATransform3DIdentity
		panel.layer?.opacity = 1.0
		CATransaction.commit()
	}

	private func focusInput(initialValue: String) {
		let expectedPresentationID = model.presentationID
		let shouldSelectAll = !initialValue.isEmpty
		if let field = inputField {
			if field.stringValue != initialValue {
				field.stringValue = initialValue
			}
			_ = CommandBarInputField.focus(
				field,
				textColor: model.colors.commandText,
				selectionFillColor: model.selectionFillColor,
				selectionTextColor: model.selectionTextColor,
				selectAll: shouldSelectAll
			)
		}
		DispatchQueue.main.async { [weak self] in
			guard let self,
			      !self.isHidden,
			      self.model.isPresented,
			      self.model.presentationID == expectedPresentationID,
			      let field = self.inputField else { return }
			let allowSelectAll = shouldSelectAll && field.stringValue == initialValue
			_ = CommandBarInputField.focus(
				field,
				textColor: self.model.colors.commandText,
				selectionFillColor: self.model.selectionFillColor,
				selectionTextColor: self.model.selectionTextColor,
				selectAll: allowSelectAll,
				onlySelectIfFocusing: true
			)
		}
	}

	func dismiss() {
		resetPanelLayer()
		isHidden = true
		delegate?.commandBarDismiss()
	}

	func hideSilently() {
		resetPanelLayer()
		isHidden = true
		model.reset()
	}

	static func disambiguatedDetail(at index: Int, in suggestions: [CommandBarSuggestion]) -> String? {
		guard suggestions.indices.contains(index) else { return nil }
		let candidate = suggestions[index]
		switch candidate.kind {
		case .search:
			return nil
		case .archive:
			return candidate.detail.isEmpty ? nil : candidate.detail
		case .web, .switchToTab:
			let normalizedTitle = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			guard !normalizedTitle.isEmpty, !candidate.detail.isEmpty else { return nil }
			let hasDuplicateTitleWithDifferentDetail = suggestions.enumerated().contains { otherIndex, other in
				otherIndex != index
					&& other.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedTitle
					&& other.detail != candidate.detail
			}
			return hasDuplicateTitleWithDifferentDetail ? candidate.detail : nil
		case .action:
			return nil
		}
	}
}

private struct SidebarInlineURLBarContent: View {
	@ObservedObject var model: CommandBarViewModel

	private var colors: BrowserColors { model.colors }

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 8) {
				Group {
					if let favicon = model.favicon {
						Image(nsImage: favicon).resizable().scaledToFit()
					} else {
						Image(systemName: model.text.isEmpty ? "magnifyingglass" : "globe")
							.font(.system(size: 13.5, weight: .regular))
							.foregroundColor(Color(nsColor: colors.secondaryText))
					}
				}
				.frame(width: 16, height: 16)
				.accessibilityHidden(true)

				CommandBarInputField(
					text: $model.text,
					placeholder: "Search or Enter URL...",
					font: .systemFont(ofSize: 13.5, weight: .medium),
					textColor: colors.commandText,
					selectionFillColor: model.selectionFillColor,
					selectionTextColor: model.selectionTextColor,
					presentationID: model.presentationID,
					isPresented: model.isPresented,
					onTextChanged: { value in model.textChanged(value) },
					onMoveSelection: { delta in model.moveSelection(by: delta) },
					onSubmit: { model.submit() },
					onCancel: { model.onDismiss?() },
					onFieldReady: { field in model.onFieldReady?(field) }
				)
				.frame(minHeight: 20, maxHeight: 22)
			}
			.padding(.horizontal, 16)
			.frame(height: 44)

			if !model.snapshot.suggestions.isEmpty {
				ScrollViewReader { proxy in
					ScrollView(.vertical) {
						VStack(spacing: 0) {
							ForEach(Array(model.snapshot.suggestions.enumerated()), id: \.offset) { index, suggestion in
								CommandBarSuggestionRow(
									model: model,
									suggestion: suggestion,
									index: index,
									rowHeight: 40,
									outerHeight: 42,
									cornerRadius: 8,
									showsWhiteIconBackingOnFavicon: true,
									showsSwitchToTabBadge: false,
									detailOverride: SidebarInlineURLBarView.disambiguatedDetail(
										at: index,
										in: model.snapshot.suggestions
									),
									useExplicitDetailOverride: true
								)
								.id(index)
							}
						}
					}
					.onValueChange(of: model.snapshot.selected) { index in proxy.scrollTo(index) }
					.onValueChange(of: model.snapshot.revision) { _ in proxy.scrollTo(model.snapshot.selected) }
				}
				.frame(height: model.listHeight)
				.padding(.horizontal, 8)
				.padding(.top, 2)
				.padding(.bottom, 8)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.transaction { $0.animation = nil }
	}
}
