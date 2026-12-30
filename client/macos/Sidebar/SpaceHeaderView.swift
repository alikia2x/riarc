import AppKit
import Combine
import QuartzCore

typealias SidebarSpaceHeaderView = SpaceHeaderView

// MARK: - Pure-AppKit Full-Bleed Space Header View

final class SpaceHeaderView: NSView, NSTextFieldDelegate {
	static let rowHeight: CGFloat = 36
	static let titleFontSize: CGFloat = 12.5
	static let doneButtonFontSize: CGFloat = 11.5
	static let ellipsisButtonSize: CGFloat = 24
	static let emptyFavoritesTopTriggerHeight: CGFloat = 9

	weak var model: SidebarViewModel?
	var isOutgoingTransition: Bool = false

	private var cancellables: Set<AnyCancellable> = []
	private var pendingCombineSyncGeneration: UInt64 = 0
	private var lastSyncedGeneration: UInt64 = 0
	private var currentTheme: SpaceTheme = .default
	var renameState = SidebarSpaceRenameState()
	var didFinishInlineSession = false
	var suppressCommitOnFocusLossForPicker = false
	var wasAnyPickerOpen = false
	var wasMenuOpen = false
	private var lastObservedSpaceID: UUID?

	var isHovered: Bool = false
	var isEllipsisHovered: Bool = false
	var isDoneHovered: Bool = false
	private var hoverTrackingArea: NSTrackingArea?

	let pillView: NSView = SpaceHeaderPillView(frame: .zero)
	let leadingGlyphView = SpaceHeaderGlyphView(frame: .zero)
	let titleLabel = NSTextField(labelWithString: "")
	let inlineRenameField = OmnibarNSTextField(frame: .zero)
	let doneButton = NSButton(title: "Done", target: nil, action: nil)
	let ellipsisButton = SquareSpaceMenuButton(frame: NSRect(x: 0, y: 0, width: ellipsisButtonSize, height: ellipsisButtonSize))
	let menuController = SpaceHeaderMenuController()

	override var isFlipped: Bool { true }
	override var acceptsFirstResponder: Bool { false }

	var isRenaming: Bool { renameState.isRenaming }

	var isPillHoverFillVisible: Bool {
		!renameState.isRenaming && (isHovered || menuController.isMenuOpen)
	}

	var activeTheme: SpaceTheme {
		model?.previewedTheme ?? model?.snapshot.activeTheme ?? currentTheme
	}

	var resolvedColors: BrowserColors {
		let isDark = BrowserAppearance.usesLightBezelInk(
			for: activeTheme,
			effectiveAppearance: effectiveAppearance
		)
		return BrowserColors(isDark: isDark)
	}

	var activeSpace: SpaceRecord? { model?.snapshot.activeSpace }

	var isHeaderVisible: Bool {
		guard let model, let space = model.snapshot.activeSpace else { return false }
		return !model.isSpaceHeaderHidden(space.id)
	}

	var hasPinnedItems: Bool { !(model?.pinnedNodes.isEmpty ?? true) }
	var isSpaceHeaderDropTarget: Bool { model?.dropTarget == .spaceHeader }

	private var shouldShowEllipsis: Bool {
		!renameState.isRenaming
			&& !(model?.hasActiveDrag ?? false)
			&& (isHovered || menuController.isMenuOpen || menuController.isAnyPickerOpen)
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		wantsLayer = true
		layer?.masksToBounds = false

		pillView.wantsLayer = true
		pillView.layer?.cornerRadius = SidebarAppearance.rowRadius
		pillView.layer?.cornerCurve = .continuous
		pillView.layer?.masksToBounds = true
		addSubview(pillView)
		pillView.addSubview(leadingGlyphView)

		titleLabel.font = .systemFont(ofSize: Self.titleFontSize, weight: .semibold)
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.maximumNumberOfLines = 1
		titleLabel.isEditable = false
		titleLabel.isSelectable = false
		titleLabel.isBordered = false
		titleLabel.drawsBackground = false
		pillView.addSubview(titleLabel)

		OmnibarFieldEditor.configureTextField(
			inlineRenameField,
			bordered: false,
			font: .systemFont(ofSize: Self.titleFontSize, weight: .semibold),
			textColor: .labelColor,
			placeholder: "Space Name"
		)
		inlineRenameField.delegate = self
		inlineRenameField.isHidden = true
		inlineRenameField.unregisterDraggedTypes()
		inlineRenameField.onDidBecomeFirstResponder = { [weak self] field in
			field.currentEditor()?.unregisterDraggedTypes()
			self?.applyRenameFieldSelectionStyle(to: field)
		}
		pillView.addSubview(inlineRenameField)

		doneButton.isBordered = false
		doneButton.bezelStyle = .regularSquare
		doneButton.focusRingType = .none
		doneButton.font = .systemFont(ofSize: Self.doneButtonFontSize, weight: .semibold)
		doneButton.target = self
		doneButton.action = #selector(handleDoneClicked)
		doneButton.setAccessibilityLabel("Done renaming Space")
		doneButton.isHidden = true
		pillView.addSubview(doneButton)

		ellipsisButton.squareSize = Self.ellipsisButtonSize
		ellipsisButton.isBordered = false
		ellipsisButton.title = ""
		ellipsisButton.imagePosition = .imageOnly
		ellipsisButton.bezelStyle = .regularSquare
		ellipsisButton.focusRingType = .none
		ellipsisButton.wantsLayer = true
		ellipsisButton.layer?.cornerRadius = 6
		ellipsisButton.layer?.cornerCurve = .continuous
		ellipsisButton.target = self
		ellipsisButton.action = #selector(handleEllipsisClicked)
		ellipsisButton.setAccessibilityLabel("Space Options")
		ellipsisButton.isHidden = true
		pillView.addSubview(ellipsisButton)

		menuController.onStateChanged = { [weak self] in
			self?.handleMenuControllerStateChanged()
		}
		menuController.onRequestRename = { [weak self] in
			guard let self, let space = self.activeSpace else { return }
			self.beginRename(space)
		}
		unregisterDraggedTypes()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	deinit { menuController.dismissAllPickers(commitTheme: false, in: nil) }

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			menuController.dismissAllPickers(commitTheme: false, in: self)
			isHovered = false
			isEllipsisHovered = false
			isDoneHovered = false
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil {
			publishHeaderFrameIfNeeded()
			consumePendingRenameIfNeeded()
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		syncAppearance(animated: false)
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
		let area = NSTrackingArea(
			rect: .zero,
			options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		hoverTrackingArea = area
	}

	// MARK: - Model Binding & State Sync

	func bind(model: SidebarViewModel, isOutgoingTransition: Bool = false) {
		self.isOutgoingTransition = isOutgoingTransition
		let sameModel = (self.model === model)
		if !sameModel {
			cancellables.removeAll()
			self.model = model
			lastObservedSpaceID = model.snapshot.activeSpace?.id

			model.objectWillChange
				.sink { [weak self] _ in
					guard let self else { return }
					self.pendingCombineSyncGeneration &+= 1
					let gen = self.pendingCombineSyncGeneration
					DispatchQueue.main.async { [weak self] in
						guard let self, self.lastSyncedGeneration < gen else { return }
						self.syncFromModel()
					}
				}
				.store(in: &cancellables)
			model.$popoverDismissToken
				.dropFirst()
				.sink { [weak self] _ in self?.menuController.dismissAllPickers(commitTheme: false, in: self) }
				.store(in: &cancellables)
			model.$editThemeRequestToken
				.dropFirst()
				.sink { [weak self] _ in
					guard let self, !self.isOutgoingTransition, let space = self.activeSpace else { return }
					self.cancelInlineRename()
					self.menuController.presentThemePicker(for: space, anchorView: self.pillView, in: self)
				}
				.store(in: &cancellables)
			model.$renameSpaceRequestToken
				.dropFirst()
				.sink { [weak self] _ in
					guard let self, !self.isOutgoingTransition, let space = self.activeSpace else { return }
					self.clearPendingRenameAsync(ifMatches: space.id)
					self.menuController.dismissAllPickers(commitTheme: false, in: self)
					self.beginRename(space)
				}
				.store(in: &cancellables)
			model.$pendingRenameSpaceID
				.sink { [weak self] _ in self?.consumePendingRenameIfNeeded() }
				.store(in: &cancellables)
			syncFromModel()
		}
		consumePendingRenameIfNeeded()
	}

	func updateTheme(_ theme: SpaceTheme, effectiveAppearance: NSAppearance? = nil) {
		currentTheme = theme
		if let effectiveAppearance, appearance?.name != effectiveAppearance.name {
			appearance = effectiveAppearance
		}
		syncAppearance(animated: false)
	}

	func syncFromModel() {
		lastSyncedGeneration = pendingCombineSyncGeneration
		let currentSpace = activeSpace
		if lastObservedSpaceID != currentSpace?.id {
			lastObservedSpaceID = currentSpace?.id
			renameState.sync(activeSpace: currentSpace)
			isDoneHovered = false
			menuController.dismissAllPickers(commitTheme: false, in: self)
			consumePendingRenameIfNeeded()
		}
		let visible = isHeaderVisible
		pillView.isHidden = !visible
		if let space = currentSpace, visible {
			titleLabel.stringValue = space.name
			if renameState.isRenaming {
				OmnibarFieldEditor.syncPlainText(renameState.draftName, into: inlineRenameField)
			}
		}
		syncAppearance(animated: false)
		needsLayout = true
		layoutSubtreeIfNeeded()
		publishHeaderFrameIfNeeded()
		invalidateIntrinsicContentSize()
	}

	func syncAppearance(animated: Bool) {
		guard let space = activeSpace, isHeaderVisible else { return }
		let colors = resolvedColors
		let isDrop = isSpaceHeaderDropTarget
		let renaming = renameState.isRenaming

		let hasIcon = !space.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		if !renaming && hasPinnedItems && (model?.snapshot.isPinnedSectionCollapsed == true) {
			leadingGlyphView.isHidden = false
			leadingGlyphView.mode = .chevronRight
			leadingGlyphView.tintColor = colors.spaceHeaderText
		} else if !renaming && hasPinnedItems && isHovered {
			leadingGlyphView.isHidden = false
			leadingGlyphView.mode = .chevronDown
			leadingGlyphView.tintColor = colors.spaceHeaderText
		} else if hasIcon {
			leadingGlyphView.isHidden = false
			leadingGlyphView.mode = .workspaceIcon(WorkspaceIconCodec.decode(space.iconName).canonical)
			leadingGlyphView.tintColor = Self.resolvedIconNSColor(colors: colors, theme: activeTheme, isDropTarget: isDrop)
		} else {
			leadingGlyphView.isHidden = true
		}
		leadingGlyphView.needsDisplay = true

		titleLabel.isHidden = renaming
		titleLabel.textColor = isDrop ? colors.text : colors.spaceHeaderText

		inlineRenameField.isHidden = !renaming
		inlineRenameField.textColor = colors.text
		if renaming { applyRenameFieldSelectionStyle(to: inlineRenameField) }

		doneButton.isHidden = !renaming
		if renaming {
			let doneColor = isDoneHovered ? colors.text : colors.spaceHeaderText
			doneButton.attributedTitle = NSAttributedString(
				string: "Done",
				attributes: [.font: NSFont.systemFont(ofSize: Self.doneButtonFontSize, weight: .semibold), .foregroundColor: doneColor]
			)
		}

		let showEllipsis = shouldShowEllipsis
		ellipsisButton.isHidden = !showEllipsis
		if showEllipsis {
			let image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Space Options")
			ellipsisButton.image = image?.withSymbolConfiguration(.init(pointSize: 12.5, weight: .semibold))
			ellipsisButton.contentTintColor = colors.spaceHeaderText
			let btnFill: NSColor = menuController.isMenuOpen ? colors.selected : (isEllipsisHovered ? colors.hover : .clear)
			ellipsisButton.layer?.backgroundColor = BrowserAppearance.resolveSRGB(btnFill).cgColor
		}

		let pillFill: NSColor = isDrop
			? colors.selected
			: ((!renaming && (isHovered || menuController.isMenuOpen)) ? colors.hover : .clear)
		applyBackgroundColor(pillFill, to: pillView.layer, animated: animated)
	}

	private func applyBackgroundColor(_ color: NSColor, to layer: CALayer?, animated: Bool) {
		guard let layer else { return }
		let target = BrowserAppearance.resolveSRGB(color).cgColor
		if animated && !DesignTokens.Motion.reduceMotion && window?.isVisible == true && layer.backgroundColor != target {
			let anim = CABasicAnimation(keyPath: "backgroundColor")
			anim.fromValue = layer.presentation()?.backgroundColor ?? layer.backgroundColor ?? NSColor.clear.cgColor
			anim.toValue = target
			anim.duration = SidebarAppearance.hoverTransitionDuration
			anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
			layer.add(anim, forKey: "pillBackground")
		}
		layer.backgroundColor = target
	}

	// MARK: - Layout & Top-Down Frame Publishing

	override var intrinsicContentSize: NSSize {
		NSSize(width: NSView.noIntrinsicMetric, height: model.map { Self.preferredHeight(for: $0) } ?? Self.rowHeight)
	}

	override func layout() {
		super.layout()
		let outerPad = SidebarAppearance.outerHorizontalPadding
		let pillWidth = max(0, bounds.width - outerPad * 2)
		pillView.frame = NSRect(x: outerPad, y: 0, width: pillWidth, height: Self.rowHeight)

		let hasIcon = activeSpace.map { !$0.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
		let reservesLeadingSlot = hasIcon || hasPinnedItems || !leadingGlyphView.isHidden
		var x: CGFloat = SidebarAppearance.tabRowLeadingInset
		if reservesLeadingSlot {
			leadingGlyphView.frame = NSRect(x: x, y: (Self.rowHeight - 16) * 0.5, width: 16, height: 16)
			x += 16 + 11
		}

		let titleH: CGFloat = 17
		let titleY = ((Self.rowHeight - titleH) * 0.5).rounded(.toNearestOrAwayFromZero)
		let trailingRightInset: CGFloat = 4
		let trailingReserved: CGFloat
		if !doneButton.isHidden {
			// Match baseline vertically with the inline rename text field.
			doneButton.frame = NSRect(x: max(x, pillWidth - trailingRightInset - 40), y: titleY, width: 40, height: titleH)
			trailingReserved = pillWidth - doneButton.frame.minX + 4
		} else if !ellipsisButton.isHidden {
			let size = Self.ellipsisButtonSize
			ellipsisButton.frame = NSRect(x: max(x, pillWidth - trailingRightInset - size), y: (Self.rowHeight - size) * 0.5, width: size, height: size)
			trailingReserved = pillWidth - ellipsisButton.frame.minX + 4
		} else {
			trailingReserved = trailingRightInset
		}

		let textWidth = max(0, pillWidth - x - trailingReserved)
		titleLabel.frame = NSRect(x: x, y: titleY, width: textWidth, height: titleH)
		inlineRenameField.frame = NSRect(x: x, y: titleY, width: textWidth, height: titleH)
		publishHeaderFrameIfNeeded()
	}

	func publishHeaderFrameIfNeeded() {
		guard let model, !isOutgoingTransition, !model.isFrozenSnapshot else { return }
		guard isHeaderVisible, bounds.height > 0 else {
			model.updateSpaceHeaderFrame(nil)
			return
		}
		var cursor = superview
		while let view = cursor {
			if let sidebar = view as? SidebarContainerView {
				let r = sidebar.convert(bounds, from: self)
				model.updateSpaceHeaderFrame(CGRect(x: r.minX, y: max(0, sidebar.bounds.height - r.maxY), width: r.width, height: r.height))
				return
			}
			cursor = view.superview
		}
	}

	// MARK: - Static Helpers

	static func preferredHeight(for model: SidebarViewModel) -> CGFloat {
		guard let space = model.snapshot.activeSpace, !model.isSpaceHeaderHidden(space.id) else { return 0 }
		return rowHeight
	}

	static func display(for snapshot: SidebarSnapshot) -> SidebarSpaceHeaderDisplay? {
		guard let space = snapshot.activeSpace else { return nil }
		return SidebarSpaceHeaderDisplay(id: space.id, title: space.name, iconName: space.iconName, theme: space.theme)
	}

	static func resolvedIconNSColor(colors: BrowserColors, theme: SpaceTheme, isDropTarget: Bool) -> NSColor {
		if let accent = colors.themeAccentColor(for: theme) { return accent }
		return colors.text
	}

	static func inlineSelectionFillColor(for colors: BrowserColors) -> NSColor {
		colors.isDark
			? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.18)
			: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.14)
	}
}

private final class SpaceHeaderPillView: NSView {
	override var isFlipped: Bool { true }
}
