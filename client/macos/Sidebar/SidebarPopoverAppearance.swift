import AppKit
import SwiftUI

enum SidebarPopoverAppearance {
	static func isDark(for theme: SpaceTheme, systemColorScheme: ColorScheme) -> Bool {
		let appearance = NSAppearance(named: systemColorScheme == .dark ? .darkAqua : .aqua)
		return BrowserAppearance.chromeUsesDarkAppearance(for: theme, effectiveAppearance: appearance)
	}

	static func resolvedSystemColorScheme(fallback: ColorScheme) -> ColorScheme {
		guard let effective = NSApp?.effectiveAppearance else {
			return fallback
		}
		return effective.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
	}

	static func nsAppearance(isDark: Bool) -> NSAppearance? {
		NSAppearance(named: isDark ? .darkAqua : .aqua)
	}
}

private struct SidebarPopoverAppearanceModifier: ViewModifier {
	let theme: SpaceTheme?
	let explicitIsDark: Bool?
	@Environment(\.colorScheme) private var environmentColorScheme

	private var resolvedIsDark: Bool {
		if let explicitIsDark {
			return explicitIsDark
		}
		let systemScheme = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: environmentColorScheme)
		return SidebarPopoverAppearance.isDark(for: theme ?? .default, systemColorScheme: systemScheme)
	}

	func body(content: Content) -> some View {
		content
			.background(PopoverWindowAppearanceBridge(isDark: resolvedIsDark))
			.preferredColorScheme(resolvedIsDark ? .dark : .light)
	}
}

private struct PopoverWindowAppearanceBridge: NSViewRepresentable {
	let isDark: Bool

	func makeNSView(context: Context) -> AppearanceSyncView {
		let view = AppearanceSyncView(frame: .zero)
		view.isDark = isDark
		return view
	}

	func updateNSView(_ nsView: AppearanceSyncView, context: Context) {
		nsView.isDark = isDark
		nsView.applyAppearanceIfPopover()
	}
}

private final class AppearanceSyncView: NSView {
	var isDark: Bool = false

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		applyAppearanceIfPopover()
		DispatchQueue.main.async { [weak self] in
			self?.applyAppearanceIfPopover()
		}
	}

	func applyAppearanceIfPopover() {
		guard let window else { return }
		let className = NSStringFromClass(type(of: window))
		let isPopoverOrPanel = (window is NSPanel) || className.localizedCaseInsensitiveContains("popover")
		guard isPopoverOrPanel else { return }
		guard let target = SidebarPopoverAppearance.nsAppearance(isDark: isDark) else { return }
		if window.appearance?.name != target.name {
			window.appearance = target
		}
		if window.contentView?.appearance?.name != target.name {
			window.contentView?.appearance = target
		}
	}
}

extension View {
	func sidebarPopoverAppearance(for theme: SpaceTheme) -> some View {
		modifier(SidebarPopoverAppearanceModifier(theme: theme, explicitIsDark: nil))
	}

	func sidebarPopoverAppearance(isDark: Bool) -> some View {
		modifier(SidebarPopoverAppearanceModifier(theme: nil, explicitIsDark: isDark))
	}
}
