import AppKit
import SwiftUI

enum ArcModalID: Equatable {
	case createProfile
	case editPinnedURL(UUID)
	case deleteSpace(UUID)
	case deleteFolder(UUID)
	case quitConfirmation
	case extensionPrompt(UInt64)
	case importWizard
	case httpAuth(UInt64)
	case jsDialog(UInt64)
	case beforeUnload(UInt64)
}

enum ArcModalKeycap: Equatable {
	case escape
	case returnKey
}

enum ArcModalButtonRole: Equatable {
	case secondary
	case primary
	case destructive
}

enum ArcModalPalette {
	static let cardHorizontalPadding: CGFloat = 30
	static let cardVerticalPadding: CGFloat = 28
	static let cardCornerRadius: CGFloat = 14
	static let defaultCardWidth: CGFloat = 420
	static let presentDuration: TimeInterval = 0.20
	static let dismissDuration: TimeInterval = 0.16
	static let hiddenCardScale: CGFloat = 0.95
	static let hiddenCardOffsetY: CGFloat = 6

	static func backdropFill(isDark: Bool) -> Color {
		Color.black.opacity(isDark ? 0.42 : 0.24)
	}

	static func cardFill(isDark: Bool) -> Color {
		isDark
			? Color(red: 0.094, green: 0.110, blue: 0.192)
			: Color(red: 0.985, green: 0.988, blue: 1.0)
	}

	static func cardBorder(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.11)
			: Color.black.opacity(0.09)
	}

	static func primaryText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.95) : Color(white: 0.10)
	}

	static func secondaryText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.72) : Color(white: 0.36)
	}

	static func mutedText(isDark: Bool) -> Color {
		isDark ? Color.white.opacity(0.50) : Color(white: 0.48)
	}

	static func inputBoxFill(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.03)
			: Color.black.opacity(0.035)
	}

	static func inputBoxBorder(isDark: Bool) -> Color {
		isDark
			? Color.white.opacity(0.14)
			: Color.black.opacity(0.14)
	}

	static func secondaryButtonFill(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return Color(red: 0.18, green: 0.20, blue: 0.37).opacity(hovered ? 0.96 : 0.78)
		}
		return Color.black.opacity(hovered ? 0.10 : 0.06)
	}

	static func secondaryButtonBorder(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return Color(red: 0.46, green: 0.49, blue: 0.88).opacity(hovered ? 0.54 : 0.34)
		}
		return Color.black.opacity(hovered ? 0.14 : 0.09)
	}

	static func primaryButtonFill(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return Color(red: 0.25, green: 0.30, blue: 0.98).opacity(hovered ? 1.0 : 0.94)
		}
		return Color(red: 0.24, green: 0.30, blue: 0.92).opacity(hovered ? 1.0 : 0.95)
	}

	static func primaryButtonBorder(isDark: Bool, enabled: Bool) -> Color {
		if isDark {
			return Color(red: 0.58, green: 0.62, blue: 1.0).opacity(enabled ? 0.46 : 0.14)
		}
		return Color.white.opacity(enabled ? 0.20 : 0.08)
	}

	static func destructiveButtonFill(isDark: Bool, hovered: Bool) -> Color {
		if isDark {
			return Color(red: 0.86, green: 0.22, blue: 0.25).opacity(hovered ? 1.0 : 0.92)
		}
		return Color(red: 0.82, green: 0.19, blue: 0.22).opacity(hovered ? 1.0 : 0.94)
	}

	static func destructiveButtonBorder(isDark: Bool, enabled: Bool) -> Color {
		Color(red: 1.0, green: 0.58, blue: 0.58).opacity(enabled ? (isDark ? 0.38 : 0.24) : 0.10)
	}
}

struct ArcKeycapHintPill: View {
	let keycap: ArcModalKeycap
	let isDark: Bool
	let onAccentSurface: Bool

	var body: some View {
		Group {
			switch keycap {
			case .escape:
				Text("ESC")
					.font(.system(size: 9.5, weight: .semibold, design: .rounded))
					.foregroundColor(
						onAccentSurface
							? Color.white.opacity(0.94)
							: (isDark ? Color.white.opacity(0.78) : Color(white: 0.30))
					)
					.padding(.horizontal, 5.5)
					.frame(height: 18)
			case .returnKey:
				Image(systemName: "return")
					.font(.system(size: 9.5, weight: .semibold))
					.foregroundColor(
						onAccentSurface
							? Color.white.opacity(0.95)
							: (isDark ? Color.white.opacity(0.78) : Color(white: 0.30))
					)
					.frame(width: 22, height: 18)
			}
		}
		.background(
			RoundedRectangle(cornerRadius: 4.5, style: .continuous)
				.fill(
					onAccentSurface
						? Color.white.opacity(0.16)
						: (isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 4.5, style: .continuous)
				.strokeBorder(
					onAccentSurface
						? Color.white.opacity(0.32)
						: (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)),
					lineWidth: 0.75
				)
		)
	}
}

struct ArcModalButton: View {
	let title: String
	let role: ArcModalButtonRole
	var keycap: ArcModalKeycap? = nil
	var isEnabled: Bool = true
	var accessibilityID: String? = nil
	let action: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	@State private var hovered = false

	private var isDark: Bool {
		colorScheme == .dark
	}

	private var onAccentSurface: Bool {
		role != .secondary
	}

	private var foregroundColor: Color {
		switch role {
		case .secondary:
			return ArcModalPalette.primaryText(isDark: isDark).opacity(isEnabled ? 0.94 : 0.48)
		case .primary, .destructive:
			return Color.white.opacity(isEnabled ? 0.98 : 0.56)
		}
	}

	private var fillColor: Color {
		switch role {
		case .secondary:
			return ArcModalPalette.secondaryButtonFill(isDark: isDark, hovered: hovered && isEnabled)
		case .primary:
			return ArcModalPalette.primaryButtonFill(isDark: isDark, hovered: hovered && isEnabled)
		case .destructive:
			return ArcModalPalette.destructiveButtonFill(isDark: isDark, hovered: hovered && isEnabled)
		}
	}

	private var borderColor: Color {
		switch role {
		case .secondary:
			return ArcModalPalette.secondaryButtonBorder(isDark: isDark, hovered: hovered && isEnabled)
		case .primary:
			return ArcModalPalette.primaryButtonBorder(isDark: isDark, enabled: isEnabled)
		case .destructive:
			return ArcModalPalette.destructiveButtonBorder(isDark: isDark, enabled: isEnabled)
		}
	}

	var body: some View {
		Button {
			guard isEnabled else { return }
			action()
		} label: {
			HStack(spacing: 7) {
				Text(title)
					.font(.system(size: 12.5, weight: onAccentSurface ? .semibold : .medium))
					.foregroundColor(foregroundColor)
					.lineLimit(1)
					.fixedSize(horizontal: true, vertical: false)

				if let keycap {
					ArcKeycapHintPill(keycap: keycap, isDark: isDark, onAccentSurface: onAccentSurface)
						.opacity(isEnabled ? 1.0 : 0.54)
				}
			}
			.padding(.horizontal, 12)
			.frame(height: 34)
			.background(
				RoundedRectangle(cornerRadius: 8.5, style: .continuous)
					.fill(fillColor)
					.opacity(isEnabled ? 1.0 : 0.48)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 8.5, style: .continuous)
					.strokeBorder(borderColor, lineWidth: 0.85)
			)
			.contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
		}
		.buttonStyle(.plain)
		.disabled(!isEnabled)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.accessibilityIdentifier(accessibilityID ?? title)
	}
}

final class ArcModalTransitionState: ObservableObject {
	static let alwaysVisible = ArcModalTransitionState(isPresented: true)

	@Published var isPresented: Bool
	@Published var animatesTransitions: Bool
	@Published var resolvedColorScheme: ColorScheme?

	init(isPresented: Bool, animatesTransitions: Bool = false, resolvedColorScheme: ColorScheme? = nil) {
		self.isPresented = isPresented
		self.animatesTransitions = animatesTransitions
		self.resolvedColorScheme = resolvedColorScheme
	}
}

private struct ArcModalAppearanceBridge<Content: View>: View {
	@ObservedObject var transitionState: ArcModalTransitionState
	let content: Content

	var body: some View {
		if let scheme = transitionState.resolvedColorScheme {
			content.environment(\.colorScheme, scheme)
		} else {
			content
		}
	}
}

private struct ArcModalTransitionStateKey: EnvironmentKey {
	static let defaultValue = ArcModalTransitionState.alwaysVisible
}

extension EnvironmentValues {
	var arcModalTransitionState: ArcModalTransitionState {
		get { self[ArcModalTransitionStateKey.self] }
		set { self[ArcModalTransitionStateKey.self] = newValue }
	}
}

private struct ArcModalCardAnimatedShell<Content: View>: View {
	@ObservedObject var transitionState: ArcModalTransitionState
	let width: CGFloat
	let isDark: Bool
	let onBackdropCancel: () -> Void
	@ViewBuilder let content: () -> Content
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var shouldAnimate: Bool {
		transitionState.animatesTransitions && !reduceMotion && !ArcMotion.shouldReduceMotion
	}

	private var cardAnimation: Animation? {
		guard shouldAnimate else { return nil }
		if transitionState.isPresented {
			if #available(macOS 14.0, *) {
				return .spring(duration: ArcModalPalette.presentDuration, bounce: 0.0)
			}
			return .spring(response: ArcModalPalette.presentDuration, dampingFraction: 1.0)
		}
		return .easeInOut(duration: ArcModalPalette.dismissDuration)
	}

	private var backdropAnimation: Animation? {
		guard shouldAnimate else { return nil }
		return transitionState.isPresented
			? .easeOut(duration: ArcModalPalette.presentDuration)
			: .easeInOut(duration: ArcModalPalette.dismissDuration)
	}

	var body: some View {
		GeometryReader { geometry in
			let clampedWidth = geometry.size.width > 0
				? min(width, max(280, geometry.size.width - 32))
				: width
			ZStack {
				ArcModalPalette.backdropFill(isDark: isDark)
					.ignoresSafeArea()
					.opacity(transitionState.isPresented ? 1.0 : 0.0)
					.animation(backdropAnimation, value: transitionState.isPresented)
					.contentShape(Rectangle())
					.onTapGesture {
						onBackdropCancel()
					}

				VStack(alignment: .leading, spacing: 16) {
					content()
				}
				.padding(.horizontal, ArcModalPalette.cardHorizontalPadding)
				.padding(.vertical, ArcModalPalette.cardVerticalPadding)
				.frame(width: clampedWidth, alignment: .leading)
				.background(
					RoundedRectangle(cornerRadius: ArcModalPalette.cardCornerRadius, style: .continuous)
						.fill(ArcModalPalette.cardFill(isDark: isDark))
				)
				.overlay(
					RoundedRectangle(cornerRadius: ArcModalPalette.cardCornerRadius, style: .continuous)
						.strokeBorder(ArcModalPalette.cardBorder(isDark: isDark), lineWidth: 0.85)
				)
				.shadow(color: Color.black.opacity(isDark ? 0.46 : 0.20), radius: 28, x: 0, y: 12)
				.scaleEffect(transitionState.isPresented ? 1.0 : ArcModalPalette.hiddenCardScale)
				.offset(y: transitionState.isPresented ? 0 : ArcModalPalette.hiddenCardOffsetY)
				.opacity(transitionState.isPresented ? 1.0 : 0.0)
				.animation(cardAnimation, value: transitionState.isPresented)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

struct ArcModalCard<Content: View>: View {
	let width: CGFloat
	let onBackdropCancel: () -> Void
	@ViewBuilder let content: () -> Content

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.arcModalTransitionState) private var transitionState

	private var isDark: Bool {
		colorScheme == .dark
	}

	init(
		width: CGFloat = ArcModalPalette.defaultCardWidth,
		onBackdropCancel: @escaping () -> Void,
		@ViewBuilder content: @escaping () -> Content
	) {
		self.width = width
		self.onBackdropCancel = onBackdropCancel
		self.content = content
	}

	var body: some View {
		ArcModalCardAnimatedShell(
			transitionState: transitionState,
			width: width,
			isDark: isDark,
			onBackdropCancel: onBackdropCancel,
			content: content
		)
	}
}

struct ArcModalTextField: NSViewRepresentable {
	@Binding var text: String
	let placeholder: String
	let isDark: Bool
	let textColor: NSColor
	let placeholderColor: NSColor
	var fontSize: CGFloat = 13.5
	var selectAllOnFocus: Bool = false
	var accessibilityIdentifier: String = "arcModalTextField"
	var accessibilityLabel: String = "Text Field"
	let onSubmit: () -> Void
	let onCancel: () -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = ArcModalAccessibleField(frame: .zero)
		field.isBordered = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.isEditable = true
		field.isSelectable = true
		field.font = .systemFont(ofSize: fontSize, weight: .regular)
		field.lineBreakMode = .byTruncatingTail
		field.cell?.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.delegate = context.coordinator
		field.setAccessibilityIdentifier(accessibilityIdentifier)
		field.setAccessibilityLabel(accessibilityLabel)
		field.onAccessibilityValueChanged = { [weak coordinator = context.coordinator] value in
			coordinator?.syncText(value)
		}
		applyStyle(to: field)
		field.stringValue = text
		DispatchQueue.main.async {
			guard let window = field.window, !field.isHiddenOrHasHiddenAncestor else { return }
			window.makeFirstResponder(field)
			if let editor = field.currentEditor() as? NSTextView {
				editor.insertionPointColor = .controlAccentColor
				if selectAllOnFocus {
					editor.selectAll(nil)
				}
			}
		}
		return field
	}

	func updateNSView(_ nsView: NSTextField, context: Context) {
		context.coordinator.parent = self
		applyStyle(to: nsView)
		let isComposing = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() == true
		if !isComposing && nsView.stringValue != text {
			nsView.stringValue = text
		}
	}

	private func applyStyle(to field: NSTextField) {
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if field.appearance?.name != targetAppearance?.name {
			field.appearance = targetAppearance
		}
		field.textColor = textColor
		field.placeholderAttributedString = NSAttributedString(
			string: placeholder,
			attributes: [
				.foregroundColor: placeholderColor,
				.font: NSFont.systemFont(ofSize: fontSize, weight: .regular)
			]
		)
		if let editor = field.currentEditor() as? NSTextView {
			editor.textColor = textColor
			editor.insertionPointColor = .controlAccentColor
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: ArcModalTextField

		init(_ parent: ArcModalTextField) {
			self.parent = parent
		}

		func syncText(_ value: String) {
			if parent.text != value {
				DispatchQueue.main.async {
					self.parent.text = value
				}
			}
		}

		func controlTextDidChange(_ obj: Notification) {
			guard let field = obj.object as? NSTextField else { return }
			if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
				return
			}
			let value = field.stringValue
			if parent.text != value {
				parent.text = value
			}
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
			if textView.hasMarkedText() {
				return false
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

private final class ArcModalAccessibleField: NSTextField {
	var onAccessibilityValueChanged: ((String) -> Void)?

	override func setAccessibilityValue(_ accessibilityValue: Any?) {
		super.setAccessibilityValue(accessibilityValue)
		onAccessibilityValueChanged?(stringValue)
	}
}

final class ArcModalOverlayHostView: NSView {
	let modalID: ArcModalID
	let transitionState: ArcModalTransitionState
	private(set) var isDismissing = false
	private(set) var activeTheme: SpaceTheme = .default
	private var presentTimer: Timer?
	private var dismissTimer: Timer?
	var onEscape: (() -> Void)?
	var onDisplacedCancel: (() -> Void)?
	var onConfirm: (() -> Void)?
	var canConfirm: (() -> Bool)?
	var onSecondaryAction: (() -> Void)?
	private(set) var hostingView: NSHostingView<AnyView>?

	init<Content: View>(
		modalID: ArcModalID,
		accessibilityIdentifier: String,
		rootView: Content,
		initiallyPresented: Bool = true,
		theme: SpaceTheme = .default,
		onEscape: @escaping () -> Void,
		onDisplacedCancel: (() -> Void)? = nil,
		onConfirm: (() -> Void)? = nil,
		canConfirm: (() -> Bool)? = nil,
		onSecondaryAction: (() -> Void)? = nil
	) {
		self.modalID = modalID
		self.activeTheme = theme
		self.transitionState = ArcModalTransitionState(isPresented: initiallyPresented)
		self.onEscape = onEscape
		self.onDisplacedCancel = onDisplacedCancel
		self.onConfirm = onConfirm
		self.canConfirm = canConfirm
		self.onSecondaryAction = onSecondaryAction
		super.init(frame: .zero)
		translatesAutoresizingMaskIntoConstraints = false
		wantsLayer = true
		setAccessibilityIdentifier(accessibilityIdentifier)

		let wrapped = ArcModalAppearanceBridge(transitionState: transitionState, content: rootView)
			.environment(\.arcModalTransitionState, transitionState)
		let hosting = NSHostingView(rootView: AnyView(wrapped))
		hosting.translatesAutoresizingMaskIntoConstraints = false
		addSubview(hosting)
		NSLayoutConstraint.activate([
			hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
			hosting.trailingAnchor.constraint(equalTo: trailingAnchor),
			hosting.topAnchor.constraint(equalTo: topAnchor),
			hosting.bottomAnchor.constraint(equalTo: bottomAnchor)
		])
		self.hostingView = hosting
		syncChromeAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func applyTheme(_ theme: SpaceTheme) {
		activeTheme = theme
		syncChromeAppearance()
	}

	override func viewDidMoveToSuperview() {
		super.viewDidMoveToSuperview()
		syncChromeAppearance()
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		syncChromeAppearance()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		syncChromeAppearance()
	}

	private func syncChromeAppearance() {
		let baseAppearance = superview?.effectiveAppearance
			?? window?.contentView?.effectiveAppearance
			?? window?.effectiveAppearance
			?? NSApp?.effectiveAppearance
		let isDark = BrowserAppearance.chromeUsesDarkAppearance(
			for: activeTheme,
			effectiveAppearance: baseAppearance
		)
		let targetScheme: ColorScheme = isDark ? .dark : .light
		if transitionState.resolvedColorScheme != targetScheme {
			transitionState.resolvedColorScheme = targetScheme
		}
		let targetAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
		if hostingView?.appearance?.name != targetAppearance?.name {
			hostingView?.appearance = targetAppearance
		}
	}

	override var acceptsFirstResponder: Bool { !isDismissing }

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isDismissing else { return nil }
		return super.hitTest(point)
	}

	func beginPresentation(animated: Bool = true) {
		presentTimer?.invalidate()
		presentTimer = nil
		dismissTimer?.invalidate()
		dismissTimer = nil
		let animate = ArcMotion.shouldAnimate(window: window, animated: animated)
		if animate {
			transitionState.animatesTransitions = false
			transitionState.isPresented = false
			let timer = Timer(timeInterval: 0.001, repeats: false) { [weak self] _ in
				guard let self, !self.isDismissing else { return }
				self.presentTimer = nil
				self.transitionState.animatesTransitions = true
				self.transitionState.isPresented = true
			}
			presentTimer = timer
			RunLoop.main.add(timer, forMode: .common)
		} else {
			transitionState.animatesTransitions = false
			transitionState.isPresented = true
		}
	}

	func dismiss(animated: Bool = true) {
		presentTimer?.invalidate()
		presentTimer = nil
		if isDismissing {
			if !animated {
				dismissTimer?.invalidate()
				dismissTimer = nil
				if superview != nil {
					removeFromSuperview()
				}
			}
			return
		}
		isDismissing = true
		detachHandlers()
		let animate = ArcMotion.shouldAnimate(window: window, animated: animated)
		if animate {
			transitionState.animatesTransitions = true
			transitionState.isPresented = false
			let timer = Timer(timeInterval: ArcModalPalette.dismissDuration + 0.02, repeats: false) { [weak self] _ in
				guard let self else { return }
				self.dismissTimer = nil
				if self.superview != nil {
					self.removeFromSuperview()
				}
			}
			dismissTimer = timer
			RunLoop.main.add(timer, forMode: .common)
		} else {
			dismissTimer?.invalidate()
			dismissTimer = nil
			transitionState.animatesTransitions = false
			transitionState.isPresented = false
			if superview != nil {
				removeFromSuperview()
			}
		}
	}

	private var isEditableTextFirstResponder: Bool {
		guard let responder = window?.firstResponder as? NSText else { return false }
		return responder.isEditable
	}

	private func isPlainEscape(_ event: NSEvent) -> Bool {
		event.type == .keyDown
			&& event.keyCode == 53
			&& event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
	}

	private func isPlainReturn(_ event: NSEvent) -> Bool {
		event.type == .keyDown
			&& (event.keyCode == 36 || event.keyCode == 76)
			&& event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
	}

	override func keyDown(with event: NSEvent) {
		if isPlainEscape(event) {
			onEscape?()
			return
		}
		if isPlainReturn(event), !isEditableTextFirstResponder, let onConfirm {
			if canConfirm?() != false {
				onConfirm()
			}
			return
		}
		super.keyDown(with: event)
	}

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		if isPlainEscape(event) {
			onEscape?()
			return true
		}
		if isPlainReturn(event), !isEditableTextFirstResponder, let onConfirm {
			if canConfirm?() != false {
				onConfirm()
			}
			return true
		}
		return super.performKeyEquivalent(with: event)
	}

	override func cancelOperation(_ sender: Any?) {
		onEscape?()
	}

	override func insertNewline(_ sender: Any?) {
		if let onConfirm, canConfirm?() != false {
			onConfirm()
		}
	}

	func detachHandlers() {
		onEscape = nil
		onDisplacedCancel = nil
		onConfirm = nil
		canConfirm = nil
		onSecondaryAction = nil
	}
}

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
		let displacedCancels: [() -> Void] = contentView.subviews.compactMap { subview in
			guard let existing = subview as? ArcModalOverlayHostView, !existing.isDismissing else {
				return nil
			}
			return existing.onDisplacedCancel
		}
		dismiss(in: window, animated: false, notify: false)

		weak var overlayRef: ArcModalOverlayHostView?
		var suppressingDismissNotification = false
		let notifyIfIdle: () -> Void = { [weak window] in
			guard let window, !isPresented(in: window) else { return }
			NotificationCenter.default.post(name: didDismissNotification, object: window)
		}
		let dismissOverlay: () -> Void = { [weak window] in
			if let overlay = overlayRef {
				overlay.dismiss(animated: true)
			} else if let window {
				dismiss(in: window, animated: true, notify: false)
			}
			if !suppressingDismissNotification {
				notifyIfIdle()
			}
		}

		let handleCancel: () -> Void = {
			suppressingDismissNotification = true
			dismissOverlay()
			suppressingDismissNotification = false
			onCancel?()
			notifyIfIdle()
		}

		let handleConfirm: (() -> Void)? = onConfirm.map { confirm in
			{
				suppressingDismissNotification = true
				dismissOverlay()
				suppressingDismissNotification = false
				confirm()
				notifyIfIdle()
			}
		}

		let handleSecondary: (() -> Void)? = onSecondaryAction.map { secondary in
			{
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
		for subview in contentView.subviews {
			if let overlay = subview as? ArcModalOverlayHostView {
				if !overlay.isDismissing {
					dismissedAnyActive = true
				}
				overlay.dismiss(animated: animated)
			}
		}
		if notify && dismissedAnyActive && !isPresented(in: window) {
			NotificationCenter.default.post(name: didDismissNotification, object: window)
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

// MARK: - Edit Pinned URL Modal

struct EditPinnedURLModalView: View {
	let favicon: NSImage?
	let iconName: String?
	let onSave: (String) -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	@State private var draftURL: String

	init(
		initialURL: String,
		favicon: NSImage? = nil,
		iconName: String? = nil,
		onSave: @escaping (String) -> Void,
		onCancel: @escaping () -> Void
	) {
		self.favicon = favicon
		self.iconName = iconName
		self.onSave = onSave
		self.onCancel = onCancel
		self._draftURL = State(initialValue: initialURL)
	}

	static func normalizedURL(_ raw: String) -> String {
		raw.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private static let allowedExplicitSchemes: Set<String> = ["http", "https", "file", "chrome", "about"]

	private static func isValidHost(_ host: String) -> Bool {
		let lower = host.lowercased()
		guard !lower.isEmpty else { return false }
		if lower == "localhost" {
			return true
		}
		if lower.hasPrefix("[") && lower.hasSuffix("]") {
			return lower.count > 2
		}
		if lower.contains(":") {
			// IPv6 literal extracted by URLComponents
			return !lower.contains(where: \.isWhitespace)
		}
		guard !lower.hasPrefix("."), !lower.hasSuffix("."), !lower.contains("..") else {
			return false
		}
		if lower.contains(".") {
			let labels = lower.split(separator: ".", omittingEmptySubsequences: false)
			guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
			return labels.allSatisfy { label in
				!label.hasPrefix("-") && !label.hasSuffix("-") && label.allSatisfy { ch in
					ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-")
				}
			}
		}
		return false
	}

	static func validatedURL(_ raw: String) -> String? {
		let trimmed = normalizedURL(raw)
		guard !trimmed.isEmpty,
		      !trimmed.contains(where: \.isWhitespace) else {
			return nil
		}

		if let range = trimmed.range(of: ":") {
			let potentialScheme = String(trimmed[..<range.lowerBound]).lowercased()
			let afterColon = String(trimmed[range.upperBound...])
			let isSchemeSyntax = !potentialScheme.isEmpty
				&& potentialScheme.first?.isLetter == true
				&& potentialScheme.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == ".") }
			let looksLikeHostPort = potentialScheme == "localhost"
				|| (afterColon.first?.isNumber == true && !afterColon.hasPrefix("//"))

			if isSchemeSyntax && !looksLikeHostPort {
				guard allowedExplicitSchemes.contains(potentialScheme),
				      let components = URLComponents(string: trimmed) else {
					return nil
				}
				switch potentialScheme {
				case "http", "https":
					guard let host = components.host, isValidHost(host) else {
						return nil
					}
					return trimmed
				case "file":
					guard !components.path.isEmpty else { return nil }
					return trimmed
				case "chrome":
					guard let host = components.host, !host.isEmpty else { return nil }
					return trimmed
				case "about":
					guard !components.path.isEmpty else { return nil }
					return trimmed
				default:
					return nil
				}
			}
		}

		let lower = trimmed.lowercased()
		let candidate: String
		if lower == "localhost" || lower.hasPrefix("localhost:") || lower.hasPrefix("localhost/") {
			candidate = "http://" + trimmed
		} else {
			candidate = "https://" + trimmed
		}
		guard let components = URLComponents(string: candidate),
		      let host = components.host,
		      isValidHost(host) else {
			return nil
		}
		return candidate
	}

	static func canSave(url: String) -> Bool {
		validatedURL(url) != nil
	}

	private var trimmedURL: String {
		Self.normalizedURL(draftURL)
	}

	private var resolvedURL: String? {
		Self.validatedURL(draftURL)
	}

	private var canSubmit: Bool {
		resolvedURL != nil
	}

	private var showsInvalidURLHint: Bool {
		!trimmedURL.isEmpty && !canSubmit
	}

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: 420, onBackdropCancel: onCancel) {
			pinnedIconBadge
				.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 8) {
				Text("Edit Pinned URL")
					.font(.system(size: 15.5, weight: .semibold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text("This is what opens first when you click this tab or its favicon.")
					.font(.system(size: 12.5, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(3)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 0) {
				ArcModalTextField(
					text: $draftURL,
					placeholder: "https://example.com",
					isDark: isDark,
					textColor: isDark ? NSColor(white: 0.96, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0),
					placeholderColor: isDark ? NSColor(white: 1.0, alpha: 0.36) : NSColor(white: 0.0, alpha: 0.36),
					fontSize: 13.5,
					selectAllOnFocus: true,
					accessibilityIdentifier: "editPinnedURLField",
					accessibilityLabel: "Pinned URL",
					onSubmit: { submitIfValid() },
					onCancel: onCancel
				)
				.frame(height: 22)
			}
			.padding(.horizontal, 12)
			.frame(height: 40)
			.background(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.strokeBorder(
						showsInvalidURLHint
							? Color.red.opacity(0.75)
							: ArcModalPalette.inputBoxBorder(isDark: isDark),
						lineWidth: 1
					)
			)

			if showsInvalidURLHint {
				Text("Enter a valid URL (for example, https://example.com).")
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(Color.red.opacity(0.92))
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "editPinnedURLCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Save",
					role: .primary,
					keycap: .returnKey,
					isEnabled: canSubmit,
					accessibilityID: "editPinnedURLSaveButton",
					action: { submitIfValid() }
				)
			}
			.padding(.top, 4)
		}
	}

	@ViewBuilder
	private var pinnedIconBadge: some View {
		if let customIcon = iconName?.trimmingCharacters(in: .whitespacesAndNewlines), !customIcon.isEmpty {
			SidebarSpaceIconView(
				iconName: customIcon,
				size: 28,
				weight: .semibold,
				color: ArcModalPalette.primaryText(isDark: isDark)
			)
			.frame(width: 40, height: 40, alignment: .leading)
		} else if let favicon {
			Image(nsImage: favicon)
				.renderingMode(.original)
				.resizable()
				.interpolation(.high)
				.scaledToFit()
				.frame(width: 38, height: 38)
		} else {
			ZStack {
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
					.frame(width: 38, height: 38)
				Image(systemName: "globe")
					.font(.system(size: 20, weight: .medium))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark).opacity(0.86))
			}
		}
	}

	private func submitIfValid() {
		guard let resolvedURL else { return }
		onSave(resolvedURL)
	}
}

// MARK: - Shared App Icon Badge

private struct ArcModalAppIconBadge: View {
	private var appIconImage: NSImage? {
		guard let icon = NSApp?.applicationIconImage, icon.size.width > 0 else {
			return nil
		}
		return icon
	}

	var body: some View {
		if let appIconImage {
			Image(nsImage: appIconImage)
				.resizable()
				.interpolation(.high)
				.scaledToFit()
				.frame(width: 40, height: 40)
				.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
		} else {
			ZStack {
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(
						LinearGradient(
							colors: [
								Color(red: 0.34, green: 0.40, blue: 0.98),
								Color(red: 0.86, green: 0.38, blue: 0.68)
							],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
					)
					.frame(width: 40, height: 40)
				Image(systemName: "safari.fill")
					.font(.system(size: 20, weight: .semibold))
					.foregroundColor(.white)
			}
		}
	}
}

// MARK: - Quit RiArc Confirmation Modal

struct QuitConfirmationModalView: View {
	static let cardWidth: CGFloat = 468

	var activeDownloadCount: Int = 0
	let onQuitDontAskAgain: () -> Void
	let onCancel: () -> Void
	let onQuit: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: Self.cardWidth, onBackdropCancel: onCancel) {
			ArcModalAppIconBadge()
				.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 6) {
				Text("Quit RiArc?")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				if activeDownloadCount > 0 {
					Text(
						activeDownloadCount == 1
							? "1 active download will be cancelled."
							: "\(activeDownloadCount) active downloads will be cancelled."
					)
					.font(.system(size: 12.5))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.fixedSize(horizontal: false, vertical: true)
				}
			}

			HStack(spacing: 8) {
				if activeDownloadCount == 0 {
					ArcModalButton(
						title: "Quit, and don't ask again",
						role: .secondary,
						accessibilityID: "quitModalDontAskAgainButton",
						action: onQuitDontAskAgain
					)
				}

				Spacer(minLength: 4)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "quitModalCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Quit",
					role: .primary,
					keycap: .returnKey,
					accessibilityID: "quitModalConfirmButton",
					action: onQuit
				)
			}
			.padding(.top, 8)
		}
	}
}

// MARK: - Delete Folder Confirmation Modal

struct DeleteFolderModalView: View {
	let onDelete: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	var body: some View {
		ArcModalCard(width: ArcModalPalette.defaultCardWidth, onBackdropCancel: onCancel) {
			ArcModalAppIconBadge()
				.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 8) {
				Text("Delete this folder?")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text("Tabs inside will be archived.")
					.font(.system(size: 13, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(2.5)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "deleteFolderModalCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Delete Folder",
					role: .destructive,
					keycap: .returnKey,
					accessibilityID: "deleteFolderModalConfirmButton",
					action: onDelete
				)
			}
			.padding(.top, 6)
		}
	}
}

// MARK: - Delete Space Confirmation Modal

struct DeleteSpaceModalView: View {
	let spaceName: String
	let iconName: String
	let theme: SpaceTheme
	let onDelete: () -> Void
	let onCancel: () -> Void

	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	private var trimmedIcon: String {
		iconName.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var badgeFillColor: Color {
		if let first = theme.colors.first {
			return Color(red: first.red, green: first.green, blue: first.blue)
		}
		return Color(red: 0.86, green: 0.22, blue: 0.25)
	}

	var body: some View {
		ArcModalCard(width: ArcModalPalette.defaultCardWidth, onBackdropCancel: onCancel) {
			ZStack {
				RoundedRectangle(cornerRadius: 11, style: .continuous)
					.fill(badgeFillColor.opacity(isDark ? 0.28 : 0.16))
					.frame(width: 40, height: 40)
					.overlay(
						RoundedRectangle(cornerRadius: 11, style: .continuous)
							.strokeBorder(badgeFillColor.opacity(isDark ? 0.55 : 0.35), lineWidth: 1)
					)

				if !trimmedIcon.isEmpty {
					SidebarSpaceIconView(
						iconName: trimmedIcon,
						size: 18,
						weight: .semibold,
						color: ArcModalPalette.primaryText(isDark: isDark)
					)
				} else {
					Image(systemName: "trash")
						.font(.system(size: 17, weight: .semibold))
						.foregroundColor(Color(red: 0.94, green: 0.32, blue: 0.34))
				}
			}
			.padding(.bottom, 2)

			VStack(alignment: .leading, spacing: 8) {
				Text("Delete \u{201C}\(spaceName)\u{201D}?")
					.font(.system(size: 16, weight: .bold))
					.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

				Text("Tabs and pinned items in this Space will be removed. Press \u{2318}Z to undo.")
					.font(.system(size: 12.5, weight: .regular))
					.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
					.lineSpacing(2.5)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack(spacing: 8) {
				Spacer(minLength: 0)

				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "deleteSpaceModalCancelButton",
					action: onCancel
				)

				ArcModalButton(
					title: "Delete Space",
					role: .destructive,
					keycap: .returnKey,
					accessibilityID: "deleteSpaceModalConfirmButton",
					action: onDelete
				)
			}
			.padding(.top, 6)
		}
	}
}
