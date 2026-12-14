import AppKit
import Security
import SecurityInterface

enum CertificatePresentationResult: Equatable {
	case presented(certificateCount: Int)
	case unavailableNoCertificates
	case windowNotVisible
	case alreadyPresenting
}

final class CertificatePanelPresenter {
	typealias SheetPresenter = (
		_ window: NSWindow,
		_ certificates: [SecCertificate],
		_ completion: @escaping () -> Void
	) -> Void

	static let shared = CertificatePanelPresenter()

	private var customSheetPresenter: SheetPresenter?
	private var activeTrampoline: CertificateSheetTrampoline?
	private(set) var isPresentingSheet = false

	var hasCustomSheetPresenter: Bool {
		customSheetPresenter != nil
	}

	init(sheetPresenter: SheetPresenter? = nil) {
		self.customSheetPresenter = sheetPresenter
	}

	static func certificates(from securityInfo: SDKSecurityInfo?) -> [SecCertificate] {
		guard let securityInfo, securityInfo.hasCertificateChain else {
			return []
		}
		return securityInfo.makeSecCertificates()
	}

	static func dismissPopoverChildWindows(in window: NSWindow) -> Bool {
		var dismissedAny = false
		for child in window.childWindows ?? [] {
			let className = NSStringFromClass(type(of: child))
			guard className.localizedCaseInsensitiveContains("popover") else {
				continue
			}
			dismissedAny = true
			window.removeChildWindow(child)
			child.orderOut(nil)
		}
		return dismissedAny
	}

	@discardableResult
	func present(
		securityInfo: SDKSecurityInfo?,
		in window: NSWindow,
		allowHiddenWindow: Bool = false,
		dismissPopovers: (() -> Void)? = nil,
		scheduleAfterPopoverDismiss: ((@escaping () -> Void) -> Void)? = nil,
		onComplete: (() -> Void)? = nil
	) -> CertificatePresentationResult {
		let certificates = Self.certificates(from: securityInfo)
		guard !certificates.isEmpty else {
			return .unavailableNoCertificates
		}
		if !allowHiddenWindow && !window.isVisible {
			return .windowNotVisible
		}
		if isPresentingSheet || window.attachedSheet != nil {
			return .alreadyPresenting
		}

		ArcTooltipController.shared.hideImmediately()
		NavigationHistoryPreviewController.shared.hideImmediately()
		dismissPopovers?()
		let hadAttachedPopover = Self.dismissPopoverChildWindows(in: window)

		isPresentingSheet = true

		let startSheet: () -> Void = { [weak self, weak window] in
			guard let self, let window else {
				self?.isPresentingSheet = false
				onComplete?()
				return
			}
			if !allowHiddenWindow && !window.isVisible {
				self.isPresentingSheet = false
				onComplete?()
				return
			}
			let finish: () -> Void = { [weak self] in
				self?.isPresentingSheet = false
				self?.activeTrampoline = nil
				onComplete?()
			}
			if let customSheetPresenter = self.customSheetPresenter {
				customSheetPresenter(window, certificates, finish)
				return
			}
			let trampoline = CertificateSheetTrampoline(onEnd: finish)
			self.activeTrampoline = trampoline
			SFCertificatePanel.shared().beginSheet(
				for: window,
				modalDelegate: trampoline,
				didEnd: #selector(CertificateSheetTrampoline.sheetDidEnd(_:returnCode:contextInfo:)),
				contextInfo: nil,
				certificates: certificates,
				showGroup: true
			)
		}

		if hadAttachedPopover {
			if let scheduleAfterPopoverDismiss {
				scheduleAfterPopoverDismiss(startSheet)
			} else {
				DispatchQueue.main.async(execute: startSheet)
			}
		} else {
			startSheet()
		}

		return .presented(certificateCount: certificates.count)
	}
}

private final class CertificateSheetTrampoline: NSObject {
	private var onEnd: (() -> Void)?

	init(onEnd: @escaping () -> Void) {
		self.onEnd = onEnd
	}

	@objc func sheetDidEnd(
		_ sheet: NSWindow?,
		returnCode: Int,
		contextInfo: UnsafeMutableRawPointer?
	) {
		let completion = onEnd
		onEnd = nil
		completion?()
	}
}
