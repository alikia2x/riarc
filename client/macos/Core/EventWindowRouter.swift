import Foundation

// MARK: - Narrow AppWindowRouting Protocol (Zero Core <-> UI Cycle)

/// Narrow window-level routing surface invoked by `AppCore` and implemented by
/// `WindowManager` so `Core` never depends on `Window` or `UI` presentation types.
protocol AppWindowRouting: AnyObject {
	func openURL(_ url: String, inWindow windowID: WindowID?)
	@discardableResult
	func newWindow(spaceID: UUID?) -> WindowID?
	func newTab(inWindow windowID: WindowID?, url: String?)
	func reopen()
	func requestQuitConfirmation()
}

// MARK: - Read-Only Multi-Window Query Provider

/// Narrow query interface supplied by `WindowManager` to `EventWindowRouter`
/// for deterministic multi-window event routing without introducing a Core -> UI import.
protocol WindowRoutingQueryProvider: AnyObject {
	func attachedWindowID(forTabHandle tabHandle: EngineTabHandle) -> WindowID?
	func windowIDDisplayingSpace(_ spaceID: UUID) -> WindowID?
	func primaryWindowID(forProfile profileID: UUID) -> WindowID?
	func mostRecentlyActiveWindowID() -> WindowID?
	func isWindowOpen(_ windowID: WindowID) -> Bool
}

// MARK: - Event Window Routing Result

enum EventWindowRouteReason: Equatable, Sendable {
	case attachedTabOwner
	case displayingTabSpace
	case activeProfileHost
	case primaryProfileWindow
	case mostRecentlyActiveWindow
}

struct EventWindowRoute: Equatable, Sendable {
	let windowID: WindowID
	let reason: EventWindowRouteReason
	let shouldRevealTab: Bool
}

// MARK: - EventWindowRouter

/// Deterministically routes `tab == 0` engine events (`RI_POPUP_CREATED` from MV3
/// service workers, `RI_EXTENSION_PROMPT_REQUESTED`) and unattached background-tab
/// prompts (`RI_JS_DIALOG_REQUESTED`, `RI_AUTH_REQUESTED`, `RI_PERMISSION_REQUESTED`,
/// `RI_DEVTOOLS_ACTIVATE_REQUESTED`) to the correct `WindowSession`.
///
/// Strict priority order:
/// 1. Attached window owning `tab` (when `tab != 0` and attached).
/// 2. Window currently displaying `tab`'s `SpaceID` (flagging `shouldRevealTab`
///    for user-blocking background prompts).
/// 3. Active `SdkBrowserHost` window for the event's profile / `primaryWindow(forProfile:)`.
/// 4. Most recently active `WindowSession`.
final class EventWindowRouter {
	private let windowTabPartitioner: WindowTabPartitioner
	private let state: WorkspaceSessionState
	weak var queryProvider: WindowRoutingQueryProvider?

	init(windowTabPartitioner: WindowTabPartitioner, state: WorkspaceSessionState) {
		self.windowTabPartitioner = windowTabPartitioner
		self.state = state
	}

	static func isBackgroundPromptEvent(_ type: ri_event_type) -> Bool {
		switch type {
		case RI_JS_DIALOG_REQUESTED,
		     RI_AUTH_REQUESTED,
		     RI_PERMISSION_REQUESTED,
		     RI_DEVTOOLS_ACTIVATE_REQUESTED:
			return true
		default:
			return false
		}
	}

	static func isTablessProfileEvent(_ type: ri_event_type) -> Bool {
		switch type {
		case RI_POPUP_CREATED,
		     RI_EXTENSION_PROMPT_REQUESTED:
			return true
		default:
			return false
		}
	}

	func route(event: EngineEvent) -> EventWindowRoute? {
		route(
			tabHandle: event.tab,
			profileHandle: event.profile,
			eventType: event.type
		)
	}

	func route(
		tabHandle: ri_handle,
		profileHandle: ri_handle,
		eventType: ri_event_type
	) -> EventWindowRoute? {
		guard let provider = queryProvider else { return nil }
		let requiresReveal = Self.isBackgroundPromptEvent(eventType)

		// 1. Attached window owning `tab` (if `tab != 0` and attached).
		if tabHandle != 0,
		   let attachedWindowID = provider.attachedWindowID(forTabHandle: EngineTabHandle(rawValue: tabHandle)),
		   provider.isWindowOpen(attachedWindowID) {
			return EventWindowRoute(
				windowID: attachedWindowID,
				reason: .attachedTabOwner,
				shouldRevealTab: false
			)
		}

		let item = (tabHandle != 0) ? state.item(forHandle: tabHandle) : nil

		// 2. Window currently displaying `tab`'s `SpaceID`.
		if let spaceID = item?.spaceID,
		   let spaceWindowID = provider.windowIDDisplayingSpace(spaceID),
		   provider.isWindowOpen(spaceWindowID) {
			return EventWindowRoute(
				windowID: spaceWindowID,
				reason: .displayingTabSpace,
				shouldRevealTab: requiresReveal
			)
		}

		// 3. Active `SdkBrowserHost` window / `WindowManager.primaryWindow(forProfile:)`.
		let resolvedProfileID = resolveProfileID(
			item: item,
			tabHandle: tabHandle,
			profileHandle: profileHandle
		)
		if let profileID = resolvedProfileID {
			if let activeHostWindowID = windowTabPartitioner.activeWindowID(forProfile: profileID),
			   provider.isWindowOpen(activeHostWindowID) {
				return EventWindowRoute(
					windowID: activeHostWindowID,
					reason: .activeProfileHost,
					shouldRevealTab: requiresReveal && tabHandle != 0
				)
			}
			if let primaryWindowID = provider.primaryWindowID(forProfile: profileID),
			   provider.isWindowOpen(primaryWindowID) {
				return EventWindowRoute(
					windowID: primaryWindowID,
					reason: .primaryProfileWindow,
					shouldRevealTab: requiresReveal && tabHandle != 0
				)
			}
		}

		// 4. Most recently active `WindowSession`.
		if let recentWindowID = provider.mostRecentlyActiveWindowID(),
		   provider.isWindowOpen(recentWindowID) {
			return EventWindowRoute(
				windowID: recentWindowID,
				reason: .mostRecentlyActiveWindow,
				shouldRevealTab: requiresReveal && tabHandle != 0
			)
		}

		return nil
	}

	private func resolveProfileID(
		item: SidebarItemRecord?,
		tabHandle: ri_handle,
		profileHandle: ri_handle
	) -> UUID? {
		if let item {
			return item.profileID
		}
		if tabHandle != 0, let runtime = state.tabRuntime.runtime(forHandle: tabHandle) {
			return runtime.profileID
		}
		if profileHandle != 0, let profileID = state.profileRuntime.profileID(forHandle: profileHandle) {
			return profileID
		}
		return nil
	}
}
