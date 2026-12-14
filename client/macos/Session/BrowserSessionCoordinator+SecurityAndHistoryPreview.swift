import AppKit

extension BrowserSessionCoordinator {
	@discardableResult
	func presentCertificatePanel(
		for info: SDKSecurityInfo?,
		presenter: CertificatePanelPresenter = .shared
	) -> CertificatePresentationResult {
		let allowHiddenWindow = !showWindow && presenter.hasCustomSheetPresenter
		if !allowHiddenWindow && !(showWindow && window.isVisible) {
			guard !CertificatePanelPresenter.certificates(from: info).isEmpty else {
				return .unavailableNoCertificates
			}
			return .windowNotVisible
		}
		return presenter.present(
			securityInfo: info,
			in: window,
			allowHiddenWindow: allowHiddenWindow,
			dismissPopovers: { [weak self] in
				self?.layout.sidebar.model.dismissAllPopovers()
				self?.layout.stage.developerModeTopBarModel.isSiteControlsPopoverPresented = false
				self?.layout.stage.developerModeTopBarModel.isPortraitPopoverPresented = false
			},
			onComplete: { [weak self] in
				self?.sidebarRestoreWebFocus()
			}
		)
	}

	func navigationHistoryEntries(for direction: NavigationHistoryDirection) -> [NavigationHistoryPreviewEntry] {
		let stack = activeTabNavigationStack()
		return NavigationHistoryMenuBuilder.entries(for: direction, in: stack).map { entry in
			NavigationHistoryPreviewEntry(
				index: entry.index,
				title: entry.displayTitle,
				url: entry.url,
				favicon: cachedFavicon(forURL: entry.url)
			)
		}
	}

	func immediateNavigationHistoryPreview(for direction: NavigationHistoryDirection) -> NavigationHistoryPreviewEntry? {
		let stack = activeTabNavigationStack()
		guard let entry = NavigationHistoryMenuBuilder.immediateEntry(for: direction, in: stack) else {
			return nil
		}
		return NavigationHistoryPreviewEntry(
			index: entry.index,
			title: entry.displayTitle,
			url: entry.url,
			favicon: cachedFavicon(forURL: entry.url)
		)
	}
}
