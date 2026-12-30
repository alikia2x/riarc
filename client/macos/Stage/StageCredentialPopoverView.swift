import AppKit
import SwiftUI

final class StageCredentialPopoverModel: ObservableObject {
	@Published var prompt: StageCredentialPrompt?
	@Published var editedUsername: String = ""

	var isPresented: Bool { prompt != nil }

	var onRespondPassword: ((UInt64, ri_password_prompt_decision, String?) -> Void)?
	var onRespondAutofill: ((UInt64, ri_autofill_prompt_decision) -> Void)?

	func setPrompt(_ newPrompt: StageCredentialPrompt?) {
		let changedID = prompt?.id != newPrompt?.id
		prompt = newPrompt
		if changedID {
			if case .password(let pw) = newPrompt {
				editedUsername = pw.username
			} else {
				editedUsername = ""
			}
		}
	}

	func accept() {
		guard let prompt else { return }
		switch prompt {
		case .password(let pw):
			let edited: String? = (editedUsername != pw.username) ? editedUsername : nil
			onRespondPassword?(pw.requestID, RI_PASSWORD_PROMPT_SAVE_OR_UPDATE, edited)
		case .autofill(let af):
			onRespondAutofill?(af.requestID, RI_AUTOFILL_PROMPT_ACCEPT)
		}
	}

	func dismiss() {
		guard let prompt else { return }
		switch prompt {
		case .password(let pw):
			onRespondPassword?(pw.requestID, RI_PASSWORD_PROMPT_DISMISS, nil)
		case .autofill(let af):
			onRespondAutofill?(af.requestID, RI_AUTOFILL_PROMPT_DISMISS)
		}
	}

	func decline() {
		guard let prompt else { return }
		switch prompt {
		case .password(let pw):
			onRespondPassword?(pw.requestID, RI_PASSWORD_PROMPT_DISMISS, nil)
		case .autofill(let af):
			onRespondAutofill?(af.requestID, RI_AUTOFILL_PROMPT_DECLINE)
		}
	}

	func neverForSite() {
		guard case .password(let pw) = prompt, pw.canOfferNever else { return }
		onRespondPassword?(pw.requestID, RI_PASSWORD_PROMPT_NEVER, nil)
	}
}

struct StageCredentialPopoverView: View {
	static let popoverWidth: CGFloat = 300

	@ObservedObject var model: StageCredentialPopoverModel
	@Environment(\.colorScheme) private var colorScheme
	@State private var primaryHovered = false
	@State private var secondaryHovered = false

	private var isDark: Bool { colorScheme == .dark }
	private var primaryText: Color { isDark ? Color.white.opacity(0.94) : Color(white: 0.10) }
	private var secondaryText: Color { isDark ? Color.white.opacity(0.62) : Color(white: 0.42) }
	private var iconCircleFill: Color { isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.06) }
	private var inputFill: Color { isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.045) }
	private var inputBorder: Color { isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10) }

	private var primaryFill: Color {
		Color.accentColor.opacity(primaryHovered ? 0.92 : 1.0)
	}

	private var secondaryFill: Color {
		if isDark {
			return Color.white.opacity(secondaryHovered ? 0.16 : 0.10)
		}
		return Color.black.opacity(secondaryHovered ? 0.10 : 0.055)
	}

	@FocusState private var isUsernameFocused: Bool

	var body: some View {
		if let prompt = model.prompt {
			VStack(alignment: .leading, spacing: 14) {
				switch prompt {
				case .password(let pw):
					passwordContent(pw)
				case .autofill(let af):
					autofillContent(af)
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 15)
			.frame(width: Self.popoverWidth)
		}
	}

	@ViewBuilder
	private func passwordContent(_ pw: SDKPasswordPrompt) -> some View {
		HStack(alignment: .center, spacing: 11) {
			Image(systemName: "key.fill")
				.font(.system(size: 14.5, weight: .semibold))
				.foregroundColor(primaryText)
				.frame(width: 34, height: 34)
				.background(Circle().fill(iconCircleFill))

			VStack(alignment: .leading, spacing: 2) {
				Text(pw.kind == .update ? "Update password?" : "Save password?")
					.font(.system(size: 14, weight: .semibold))
					.foregroundColor(primaryText)
				Text(pw.displayHost)
					.font(.system(size: 11.5))
					.foregroundColor(secondaryText)
					.lineLimit(1)
			}
			Spacer(minLength: 0)
		}

		VStack(spacing: 8) {
			VStack(alignment: .leading, spacing: 4) {
				Text("Username")
					.font(.system(size: 11, weight: .medium))
					.foregroundColor(secondaryText)
				TextField("Username", text: $model.editedUsername)
					.textFieldStyle(.plain)
					.font(.system(size: 12.5))
					.foregroundColor(primaryText)
					.focused($isUsernameFocused)
					.onSubmit {
						model.accept()
					}
					.padding(.horizontal, 10)
					.frame(height: 30)
					.background(
						RoundedRectangle(cornerRadius: 8, style: .continuous)
							.fill(inputFill)
					)
					.overlay(
						RoundedRectangle(cornerRadius: 8, style: .continuous)
							.strokeBorder(
								isUsernameFocused ? Color.accentColor.opacity(0.65) : inputBorder,
								lineWidth: isUsernameFocused ? 1.2 : 0.6
							)
					)
			}

			HStack {
				Text("Password")
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(secondaryText)
				Spacer()
				Text(pw.maskedPassword)
					.font(.system(size: 12.5, weight: .medium, design: .monospaced))
					.foregroundColor(primaryText)
			}
			.padding(.horizontal, 10)
			.frame(height: 30)
			.background(
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.fill(inputFill.opacity(0.65))
			)
		}

		HStack(spacing: 8) {
			if pw.canOfferNever {
				Button("Never") {
					model.neverForSite()
				}
				.buttonStyle(.plain)
				.font(.system(size: 12, weight: .medium))
				.foregroundColor(secondaryText)
				.padding(.horizontal, 4)
				Spacer(minLength: 4)
			}

			Button {
				model.dismiss()
			} label: {
				Text("Not Now")
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundColor(primaryText)
					.frame(maxWidth: pw.canOfferNever ? nil : .infinity)
					.padding(.horizontal, pw.canOfferNever ? 12 : 0)
					.frame(height: 32)
					.background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(secondaryFill))
			}
			.buttonStyle(.plain)
			.onHover { secondaryHovered = $0 }
			.arcHoverTransition(value: secondaryHovered)

			Button {
				model.accept()
			} label: {
				Text(pw.kind == .update ? "Update" : "Save")
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundColor(.white)
					.frame(maxWidth: pw.canOfferNever ? nil : .infinity)
					.padding(.horizontal, pw.canOfferNever ? 16 : 0)
					.frame(height: 32)
					.background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(primaryFill))
			}
			.buttonStyle(.plain)
			.onHover { primaryHovered = $0 }
			.arcHoverTransition(value: primaryHovered)
		}
	}

	@ViewBuilder
	private func autofillContent(_ af: SDKAutofillPrompt) -> some View {
		let symbol: String = {
			switch af.kind {
			case .saveAddress, .updateAddress: return "person.text.rectangle"
			case .saveCard, .saveCVC: return "creditcard.fill"
			}
		}()

		HStack(alignment: .center, spacing: 11) {
			Image(systemName: symbol)
				.font(.system(size: 14.5, weight: .semibold))
				.foregroundColor(primaryText)
				.frame(width: 34, height: 34)
				.background(Circle().fill(iconCircleFill))

			VStack(alignment: .leading, spacing: 2) {
				Text(af.resolvedTitle)
					.font(.system(size: 14, weight: .semibold))
					.foregroundColor(primaryText)
				if !af.resolvedPrimaryLine.isEmpty {
					Text(af.resolvedPrimaryLine)
						.font(.system(size: 12))
						.foregroundColor(secondaryText)
						.lineLimit(2)
				}
				if !af.resolvedSecondaryLine.isEmpty {
					Text(af.resolvedSecondaryLine)
						.font(.system(size: 11))
						.foregroundColor(secondaryText.opacity(0.85))
						.lineLimit(2)
				}
			}
			Spacer(minLength: 0)
		}

		HStack(spacing: 8) {
			Button {
				model.decline()
			} label: {
				Text(af.resolvedDeclineLabel)
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundColor(primaryText)
					.frame(maxWidth: .infinity)
					.frame(height: 32)
					.background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(secondaryFill))
			}
			.buttonStyle(.plain)
			.onHover { secondaryHovered = $0 }
			.arcHoverTransition(value: secondaryHovered)

			Button {
				model.accept()
			} label: {
				Text(af.resolvedAcceptLabel)
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundColor(.white)
					.frame(maxWidth: .infinity)
					.frame(height: 32)
					.background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(primaryFill))
			}
			.buttonStyle(.plain)
			.onHover { primaryHovered = $0 }
			.arcHoverTransition(value: primaryHovered)
		}
	}
}

final class StageCredentialPopoverController: NSObject {
	private var popover: NSPopover?
	private var hostingController: NSHostingController<StageCredentialPopoverView>?
	private weak var model: StageCredentialPopoverModel?
	private(set) weak var anchoredView: NSView?
	private(set) var anchoredRect: NSRect = .zero
	private(set) var presentedPromptID: String?
	private var keyEventMonitor: Any?
	private var layoutObserver: NSObjectProtocol?
	private let focusLockID = UUID()
	private weak var focusLockedLayout: ArcLayoutContainerView?
	private var headlessShown = false

	var isPopoverShown: Bool {
		headlessShown || popover?.isShown == true
	}

	var popoverWindow: NSWindow? {
		hostingController?.view.window
	}

	var popoverContentSize: NSSize {
		popover?.contentSize ?? .zero
	}

	var contentViewController: NSViewController? {
		hostingController
	}

	func sync(
		prompt: StageCredentialPrompt?,
		model: StageCredentialPopoverModel,
		anchorView: NSView?,
		anchorRect: NSRect? = nil,
		appearance: NSAppearance? = nil
	) {
		model.setPrompt(prompt)
		guard let prompt else {
			dismiss()
			return
		}
		let promptChanged = (presentedPromptID != prompt.id)
		presentedPromptID = prompt.id

		let previousAnchor = anchoredView
		let resolvedRect = anchorRect ?? anchorView?.bounds ?? .zero
		let anchorViewChanged = (previousAnchor !== anchorView)
		let anchorRectChanged = (anchoredRect != resolvedRect)
		anchoredView = anchorView
		anchoredRect = resolvedRect

		guard let anchorView,
		      let window = anchorView.window,
		      window.isVisible,
		      !anchorView.isHiddenOrHasHiddenAncestor,
		      anchorView.bounds.width > 0,
		      anchorView.bounds.height > 0 else {
			closePopoverOnly()
			return
		}

		let popover = ensurePopover(model: model)
		if popover.appearance?.name != appearance?.name {
			popover.appearance = appearance
		}
		updatePopoverContentSize(popover)

		let positioningRect = resolvedRect.isEmpty ? anchorView.bounds : resolvedRect
		let edge: NSRectEdge = anchorView.isFlipped ? .maxY : .minY
		if isPopoverShown {
			if !anchorViewChanged {
				if NSApp.activationPolicy() != .prohibited,
				   anchorRectChanged || popover.positioningRect != positioningRect {
					popover.positioningRect = positioningRect
				}
				if promptChanged {
					scheduleDeferredContentSizeUpdate(for: prompt.id)
				}
				acquireFocusLock(for: window)
				installKeyMonitorIfNeeded()
				installLayoutObserverIfNeeded(for: window)
				return
			}
			let wasAnimated = popover.animates
			popover.animates = false
			popover.close()
			if NSApp.activationPolicy() == .prohibited {
				headlessShown = true
			} else {
				popover.show(relativeTo: positioningRect, of: anchorView, preferredEdge: edge)
			}
			popover.animates = wasAnimated
			acquireFocusLock(for: window)
			installKeyMonitorIfNeeded()
			installLayoutObserverIfNeeded(for: window)
			scheduleDeferredContentSizeUpdate(for: prompt.id)
			return
		}

		if NSApp.activationPolicy() == .prohibited {
			headlessShown = true
		} else {
			popover.show(relativeTo: positioningRect, of: anchorView, preferredEdge: edge)
		}
		acquireFocusLock(for: window)
		installKeyMonitorIfNeeded()
		installLayoutObserverIfNeeded(for: window)
		scheduleDeferredContentSizeUpdate(for: prompt.id)
	}

	func dismiss() {
		presentedPromptID = nil
		anchoredView = nil
		anchoredRect = .zero
		closePopoverOnly()
	}

	private func closePopoverOnly() {
		removeKeyMonitor()
		removeLayoutObserver()
		releaseFocusLock()
		headlessShown = false
		if let popover, popover.isShown {
			popover.close()
		}
	}

	private func acquireFocusLock(for window: NSWindow) {
		guard let layout = window.contentView as? ArcLayoutContainerView else {
			releaseFocusLock()
			return
		}
		if focusLockedLayout === layout {
			layout.overlayController.acquireFocusLock(.anchoredPanel(focusLockID))
			return
		}
		releaseFocusLock()
		focusLockedLayout = layout
		layout.overlayController.acquireFocusLock(.anchoredPanel(focusLockID))
	}

	private func releaseFocusLock() {
		guard let layout = focusLockedLayout else { return }
		focusLockedLayout = nil
		layout.overlayController.releaseFocusLock(.anchoredPanel(focusLockID))
	}

	func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
		guard isPopoverShown,
		      event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
		      let model,
		      model.isPresented else {
			return event
		}
		let isPopoverWindow = (popoverWindow != nil && event.window === popoverWindow)
		let isAnchorWindow = (anchoredView?.window != nil && event.window === anchoredView?.window)
		guard isPopoverWindow || isAnchorWindow else {
			return event
		}
		if IMECompositionGuard.hasActiveMarkedText(in: event.window ?? NSApp?.keyWindow)
			|| (popoverWindow != nil && IMECompositionGuard.hasActiveMarkedText(in: popoverWindow)) {
			return event
		}
		if isAnchorWindow && !isPopoverWindow,
		   let layout = event.window?.contentView as? ArcLayoutContainerView,
		   layout.overlayController.focusLockOwners.contains(where: { $0 != .anchoredPanel(self.focusLockID) })
			|| !layout.commandBar.isHidden
			|| !layout.inlineURLBar.isHidden
			|| layout.stage.findModel.isPresented {
			return event
		}
		switch event.keyCode {
		case 53: // Escape -> dismiss
			model.dismiss()
			return nil
		case 36, 76: // Return / Enter -> accept/save
			model.accept()
			return nil
		default:
			return event
		}
	}

	private func installKeyMonitorIfNeeded() {
		guard keyEventMonitor == nil, NSApp.activationPolicy() != .prohibited else { return }
		keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard let self else { return event }
			return self.handleKeyEvent(event)
		}
	}

	private func removeKeyMonitor() {
		if let keyEventMonitor {
			NSEvent.removeMonitor(keyEventMonitor)
			self.keyEventMonitor = nil
		}
	}

	private func installLayoutObserverIfNeeded(for window: NSWindow) {
		guard let layout = window.contentView as? ArcLayoutContainerView else {
			removeLayoutObserver()
			return
		}
		removeLayoutObserver()
		layoutObserver = NotificationCenter.default.addObserver(
			forName: ArcLayoutContainerView.sidebarPresentationDidChangeNotification,
			object: layout,
			queue: .main
		) { [weak self, weak layout] _ in
			guard let self,
			      let layout,
			      let model = self.model,
			      let prompt = model.prompt else {
				return
			}
			if layout.isHTML5FullScreen {
				self.closePopoverOnly()
				return
			}
			let nextAnchor = layout.resolvePermissionPopoverAnchor()
			let isDarkChrome = BrowserAppearance.chromeUsesDarkAppearance(
				for: layout.activeTheme,
				effectiveAppearance: layout.effectiveAppearance
			)
			self.sync(
				prompt: prompt,
				model: model,
				anchorView: nextAnchor.view,
				anchorRect: nextAnchor.rect,
				appearance: NSAppearance(named: isDarkChrome ? .darkAqua : .aqua)
			)
		}
	}

	private func removeLayoutObserver() {
		if let layoutObserver {
			NotificationCenter.default.removeObserver(layoutObserver)
			self.layoutObserver = nil
		}
	}

	private func ensurePopover(model: StageCredentialPopoverModel) -> NSPopover {
		if let popover, let hostingController {
			if self.model !== model {
				self.model = model
				hostingController.rootView = StageCredentialPopoverView(model: model)
			}
			return popover
		}
		self.model = model
		let hosting = NSHostingController(rootView: StageCredentialPopoverView(model: model))
		if #available(macOS 13.0, *) {
			hosting.sizingOptions = .preferredContentSize
		}
		let newPopover = NSPopover()
		newPopover.behavior = .applicationDefined
		newPopover.animates = true
		newPopover.contentViewController = hosting
		self.hostingController = hosting
		self.popover = newPopover
		return newPopover
	}

	private func updatePopoverContentSize(_ popover: NSPopover) {
		guard let hostingView = hostingController?.view else { return }
		hostingView.layoutSubtreeIfNeeded()
		let fitting = hostingView.fittingSize
		let size = NSSize(
			width: max(StageCredentialPopoverView.popoverWidth, fitting.width.rounded(.up)),
			height: max(120, fitting.height.rounded(.up))
		)
		if popover.contentSize != size {
			popover.contentSize = size
		}
	}

	private func scheduleDeferredContentSizeUpdate(for promptID: String) {
		DispatchQueue.main.async { [weak self] in
			guard let self,
			      self.presentedPromptID == promptID,
			      self.isPopoverShown,
			      let popover = self.popover else {
				return
			}
			self.updatePopoverContentSize(popover)
		}
	}

	deinit {
		dismiss()
	}
}
