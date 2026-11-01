# RFC 0003: Page Context Menus and Request Lifecycle

- Status: Draft
- Date: 2026-11-03

## Summary

This RFC specifies the C ABI contract, coordinate transformation, request lifecycle state machine, and native AppKit presentation for web page context menus (`RI_CONTEXT_MENU_REQUESTED`). The Chromium adapter intercepts `WebContentsDelegate::HandleContextMenu`, captures originating frame and navigation context under a monotonic `request_id`, converts Blink viewport coordinates to Cocoa screen coordinates, and notifies the renderer when the menu closes. The native client constructs and tracks an AppKit `NSMenu` and completes each request through explicit execution or dismissal calls across the C ABI.

## Context and Motivation

[riarc.h](../../sdk/include/riarc.h) defines `RI_CONTEXT_MENU_REQUESTED`, `RI_CAP_CONTEXT_MENU`, and `ri_context_menu_data`, while [sdk-abi.md](../specs/sdk-abi.md) outlines basic context menu delegation. However, [ri_sdk.mm](../../sdk/chromium/ri_sdk.mm) does not yet implement `HandleContextMenu` or advertise `RI_CAP_CONTEXT_MENU`, and the existing C ABI definition has four gaps that prevent a complete implementation:

1. One-way notification without request completion: When a renderer triggers a context menu, Chromium expects the embedder to call `WebContents::SetShowingContextMenu(true)` while the menu is open and `WebContents::NotifyContextMenuClosed(link_followed)` when the menu closes. Without an explicit dismissal/execution C ABI call, the renderer remains in a context-menu-active state after the native `NSMenu` closes.
2. Source-aware link navigation: Opening a context-menu link in the current tab or a new tab requires the originating `RenderFrameHost` identity, referrer policy, initiator origin, and site instance captured in `content::ContextMenuParams`. Calling `tab_create` or `tab_navigate` with a bare URL string loses referrer headers, initiator security context, and frame-scoped navigation semantics.
3. Unfiltered vs. validated link URLs: `content::ContextMenuParams` distinguishes `link_url` (validated for navigation) from `unfiltered_link_url` (raw text for Copy Link Address).
4. Ambiguous coordinate space: Upstream `ContextMenuParams::x` and `y` are expressed in DIPs relative to the top-left corner of the `WebContents` view, whereas AppKit `NSMenu.popUp(positioning:at:in:)` and `sdk-abi.md` use screen or view coordinates with a bottom-left origin.

## Detailed Design

### Chromium Adapter Integration

#### 1. Interception and State Capture (`Tab::HandleContextMenu`)

`Tab` in [ri_sdk.mm](../../sdk/chromium/ri_sdk.mm) overrides `content::WebContentsDelegate::HandleContextMenu(content::RenderFrameHost &render_frame_host, const content::ContextMenuParams &params)`:

1. If no SDK event callback is registered (`Engine::Get().callback == nullptr`), `HandleContextMenu` returns `true` without storing state, suppressing stock Chrome Views/Cocoa context menus so unowned Chrome browser actions cannot run.
2. Any previously pending or tracking context menu request on the same `Tab` is superseded and closed (`CancelActiveContextMenu()`).
3. The adapter allocates a monotonic `request_id = Engine::Get().Next()` and stores a `ContextMenuRequest` on `Tab` containing:
   - `request_id`: Monotonic 64-bit identifier.
   - `rfh_id`: `render_frame_host.GetGlobalId()` (`content::GlobalRenderFrameHostId`).
   - `document_epoch`: The tab's current `document_epoch_` at the time of the request.
   - `params`: A copy of `content::ContextMenuParams` (retaining validated `link_url`, `unfiltered_link_url`, `src_url`, `frame_url`, `referrer_policy`, `selection_text`, `media_type`, `edit_flags`, and `properties`).
   - `showing`: Set to `true` alongside `contents_->SetShowingContextMenu(true)`.
4. `HandleContextMenu` posts `RI_CONTEXT_MENU_REQUESTED` through `Engine::Get().Emit(...)` and returns `true`.

#### 2. Coordinate Conversion

`ContextMenuParams::x` and `y` represent DIP offsets from the top-left of `contents_->GetNativeView().GetNativeNSView()`. Before emitting `RI_CONTEXT_MENU_REQUESTED`, the adapter converts `(params.x, params.y)` into Cocoa screen coordinates (points, origin at bottom-left of the primary screen):

1. Obtain `NSView *web_view = contents_->GetNativeView().GetNativeNSView()` and its `NSWindow *window = web_view.window`.
2. Regardless of whether `web_view.isFlipped` is true or false, compute the point in `web_view` bounds corresponding to `(params.x, params.y)` from the top-left corner:
   - If `web_view.isFlipped`: `local_point = NSMakePoint(params.x, params.y)`.
   - If not flipped: `local_point = NSMakePoint(params.x, NSHeight(web_view.bounds) - params.y)`.
3. Convert to window coordinates: `window_point = [web_view convertPoint:local_point toView:nil]`.
4. Convert to screen coordinates: `screen_point = [window convertPointToScreen:window_point]`.
5. Store ` static_cast<int32_t>(std::lround(screen_point.x))` and `static_cast<int32_t>(std::lround(screen_point.y))` in `ri_context_menu_data.x` and `ri_context_menu_data.y`. If `window` is null (detached tab), the request is cancelled immediately.

#### 3. Request Lifecycle State Machine

Each `ContextMenuRequest` on a `Tab` follows a strict lifecycle:

```text
[Created in HandleContextMenu]
       |  (SetShowingContextMenu(true), PostTask RI_CONTEXT_MENU_REQUESTED)
       v
    PENDING / SHOWING
       |
       +---> tab_context_menu_execute(tab, request_id, action, out_tab)
       |        -> Executes action, calls FinishContextMenu(link_followed), retires request
       |
       +---> tab_context_menu_dismiss(tab, request_id)
       |        -> Calls FinishContextMenu(false), retires request
       |
       +---> Invalidation (DidStartNavigation in primary main frame, RenderFrameDeleted
                for rfh_id, PrimaryMainFrameRenderProcessGone, tab_detach, tab_close,
                set_event_callback replacement, or a newer HandleContextMenu)
                -> Calls FinishContextMenu(false), retires request
```

`FinishContextMenu(bool link_followed)` ensures `contents_->SetShowingContextMenu(false)` and `contents_->NotifyContextMenuClosed(params_.link_followed)` are invoked exactly once per request while `contents_` is alive.

#### 4. Action Execution Semantics

When the client invokes `tab_context_menu_execute(tab, request_id, action, &out_tab)`:
- The adapter verifies `tab` is valid, owns an active `ContextMenuRequest` with matching `request_id` and `document_epoch_`, and that `content::RenderFrameHost::FromID(req.rfh_id)` is still live. If the request was already completed or invalidated, the call returns `RI_CANCELLED`.
- Supported actions execute as follows:
  - `RI_CONTEXT_ACTION_BACK`: Calls `controller.GoBack()` if `CanGoBack()`.
  - `RI_CONTEXT_ACTION_FORWARD`: Calls `controller.GoForward()` if `CanGoForward()`.
  - `RI_CONTEXT_ACTION_RELOAD`: Calls `controller.Reload(content::ReloadType::NORMAL, false)`.
  - `RI_CONTEXT_ACTION_OPEN_LINK_CURRENT_TAB`: Validates `params.link_url.is_valid()`, builds `content::OpenURLParams` from the captured `RenderFrameHost` and `ContextMenuParams` (preserving `referrer`, `initiator_origin`, `source_site_instance`, and `PAGE_TRANSITION_LINK`), loads into `tab`, and sets `*out_tab = tab`.
  - `RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB`: Validates `params.link_url.is_valid()`, creates a new SDK `Tab` in the same profile, navigates it using the source-aware `LoadURLParams` derived from the captured frame and `ContextMenuParams`, and writes the new handle to `*out_tab` (single ownership handoff; no duplicate `RI_POPUP_CREATED` event is emitted).
  - `RI_CONTEXT_ACTION_COPY_LINK_ADDRESS`: Writes `params.unfiltered_link_url.spec()` (falling back to `params.link_url.spec()`) to `NSPasteboard.generalPasteboard`.
  - `RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS`: Writes `params.src_url.spec()` to `NSPasteboard.generalPasteboard`.
  - `RI_CONTEXT_ACTION_UNDO`, `RI_CONTEXT_ACTION_REDO`, `RI_CONTEXT_ACTION_CUT`, `RI_CONTEXT_ACTION_COPY`, `RI_CONTEXT_ACTION_PASTE`, `RI_CONTEXT_ACTION_PASTE_AND_MATCH_STYLE`, `RI_CONTEXT_ACTION_DELETE`, `RI_CONTEXT_ACTION_SELECT_ALL`: Dispatches the corresponding editing operation on `contents_`.
- Immediately after executing the action, the adapter calls `FinishContextMenu(...)` and retires the request so a request can never execute twice.

### C ABI Boundary

In [riarc.h](../../sdk/include/riarc.h), `ri_event` already carries `uint64_t request_id`, `ri_handle tab`, and `const ri_context_menu_data *context_menu`.

1. Context menu action enumeration:

```c
/* Actions executable against an active RI_CONTEXT_MENU_REQUESTED request_id. */
typedef enum ri_context_menu_action {
	RI_CONTEXT_ACTION_NONE = 0,
	RI_CONTEXT_ACTION_BACK = 1,
	RI_CONTEXT_ACTION_FORWARD = 2,
	RI_CONTEXT_ACTION_RELOAD = 3,
	RI_CONTEXT_ACTION_OPEN_LINK_CURRENT_TAB = 4,
	RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB = 5,
	RI_CONTEXT_ACTION_COPY_LINK_ADDRESS = 6,
	RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS = 7,
	RI_CONTEXT_ACTION_UNDO = 8,
	RI_CONTEXT_ACTION_REDO = 9,
	RI_CONTEXT_ACTION_CUT = 10,
	RI_CONTEXT_ACTION_COPY = 11,
	RI_CONTEXT_ACTION_PASTE = 12,
	RI_CONTEXT_ACTION_PASTE_AND_MATCH_STYLE = 13,
	RI_CONTEXT_ACTION_DELETE = 14,
	RI_CONTEXT_ACTION_SELECT_ALL = 15
} ri_context_menu_action;
```

2. `ri_context_menu_data` payload contract:
   - `x`, `y`: Screen coordinates in Cocoa points (origin at bottom-left of primary display).
   - `link_url`: Borrowed UTF-8 validated target URL string (empty `""` if not on a link).
   - `src_url`: Borrowed UTF-8 media/image source URL string (empty `""` if not on a media element).
   - `selection_text`: Borrowed UTF-8 selected text (empty `""` if no selection).
   - `can_copy`, `can_cut`, `can_paste`, `can_undo`, `can_redo`, `is_editable`: Non-zero when the corresponding capability is enabled for the clicked node.
   - `event->request_id`: Monotonic request token identifying this context menu transaction.

3. `ri_api_v2` function table additions:

```c
	/* Context menu commands and request completion */
	ri_status (*tab_execute_edit_command)(ri_handle tab, const char *command);
	ri_status (*tab_context_menu_execute)(ri_handle tab, uint64_t request_id,
										  ri_context_menu_action action, ri_handle *out_tab);
	ri_status (*tab_context_menu_dismiss)(ri_handle tab, uint64_t request_id);
```

Return code semantics:
- `tab_context_menu_execute`:
  - `RI_OK`: Action executed and request retired. For `RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB`, `*out_tab` receives the new tab handle; for other actions, `out_tab` (if non-null) is set to `0` or `tab`.
  - `RI_INVALID_HANDLE`: `tab` is not an open tab handle.
  - `RI_INVALID_ARGUMENT`: `action` is invalid, or `action == RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB` and `out_tab == NULL`.
  - `RI_CANCELLED`: `request_id` is unknown, already completed, or invalidated by navigation/frame destruction.
  - `RI_NOT_READY`: Target action is not applicable to the captured context (e.g. `OPEN_LINK_NEW_TAB` when `link_url` is empty).
- `tab_context_menu_dismiss`:
  - `RI_OK`: Active request retired and renderer notified.
  - `RI_CANCELLED`: `request_id` was already retired or invalidated.
  - `RI_INVALID_HANDLE`: `tab` is not an open tab handle.

### Native Client Integration

When `BrowserSessionCoordinator` receives `RI_CONTEXT_MENU_REQUESTED`:

1. Pre-flight validation:
   - Verify `event.tab == activeHandle`, `window.isVisible`, and `event.context_menu != nil`.
   - If the tab is no longer active or the command bar is covering the stage, immediately call `api.pointee.tab_context_menu_dismiss?(event.tab, event.request_id)` and return.

2. Snapshot and Menu Composition:
   - Copy `request_id`, `tab`, `x`, `y`, `link_url`, `src_url`, `selection_text`, and editing flags out of the borrowed `ri_context_menu_data` struct before returning from the C callback.
   - Build an AppKit `NSMenu` according to the active context:
     - Link context (`!link_url.isEmpty`): "Open Link in New Tab", "Open Link", "Copy Link Address".
     - Image/media context (`!src_url.isEmpty`): "Copy Image Address", "Open Image in New Tab".
     - Editable context (`is_editable != 0`): "Undo", "Redo", separator, "Cut", "Copy", "Paste", "Paste and Match Style", "Delete", "Select All" (enabled per `can_*` flags).
     - Non-editable selection context (`!selection_text.isEmpty && is_editable == 0`): "Copy".
     - Page context (when none of the above apply): "Back" (enabled if `canGoBack`), "Forward" (enabled if `canGoForward`), "Reload", separator, "Select All".

3. Presentation and Tracking Lifecycle:
   - Convert the Cocoa screen point `NSPoint(x: CGFloat(data.x), y: CGFloat(data.y))` to window coordinates via `window.convertPoint(fromScreen:)`, then to `layout.stage` coordinates via `layout.stage.convert(_:from: nil)`.
   - Retain a reference to the active `NSMenu` associated with `(tab, request_id)`.
   - If `RI_NAVIGATION_STARTED`, `RI_RENDERER_TERMINATED`, `RI_CLOSE_REQUESTED`, or tab switching occurs while the menu is tracking, call `menu.cancelTracking()` immediately.
   - Present the menu using `menu.popUp(positioning: nil, at: stagePoint, in: layout.stage)`.
   - When `popUp` returns:
     - If the user selected an item, invoke `tab_context_menu_execute(tab, request_id, selectedAction, &outTab)`. If a new tab handle is returned (`outTab != 0`), append it to the coordinator's tab list and select it.
     - If no item was selected (user pressed Escape, clicked outside, or tracking was cancelled), invoke `tab_context_menu_dismiss(tab, request_id)`.

## Drawbacks and Invariants

- Single-completion invariant: Every `RI_CONTEXT_MENU_REQUESTED` event must result in at most one `tab_context_menu_execute` call or one `tab_context_menu_dismiss` call, and the adapter guarantees `NotifyContextMenuClosed` is called even if the client closes the tab without dismissing first.
- Single new-tab handoff invariant: `RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB` returns the newly created `ri_handle` synchronously through `*out_tab` and never emits a redundant `RI_POPUP_CREATED` or `RI_NEW_TAB_REQUESTED` event.
- Nested runloop safety: `NSMenu.popUp(positioning:at:in:)` spins a modal event tracking loop on the main thread during which queued Chromium tasks and SDK events can fire. The coordinator must re-verify tab existence after `popUp` returns and rely on the adapter's `request_id` / `document_epoch` check to reject stale actions.

## Alternatives Considered

- Presenting Chromium's stock `RenderViewContextMenuMac` / `MenuRunner`: Rejected because Chrome's context menu hierarchy pulls in `Browser*` window commands ("Open Link in New Window", "Open Link in Incognito Window", profile switcher, Lens, Translate, Reading Mode) that bypass the C ABI and violate native window ownership.
- Exporting a generic recursive menu item tree over the C ABI: Rejected because the native client needs full control over menu grouping, SF Symbols, and Arc-specific actions (such as "Open in Peek" or "Pin to Sidebar"). Semantic context data plus stable action IDs keeps the ABI compact and resilient across Chromium upgrades.
- Navigating context-menu links via client-side `tab_create(profile, link_url)`: Rejected because it strips the originating frame's `Referrer`, `Origin`, and `SiteInstance`, breaking sites that validate `Referer` or `Sec-Fetch-Site` headers on link clicks.

## Upstream References

The following are external upstream source references in the pinned Chromium 155.0.8059.84 tree:

- `content/public/browser/web_contents_delegate.h`: `HandleContextMenu` interception contract.
- `content/public/browser/context_menu_params.h` and `third_party/blink/public/common/context_menu_data/untrustworthy_context_menu_params.h`: `ContextMenuParams` fields (`x`, `y`, `link_url`, `unfiltered_link_url`, `src_url`, `selection_text`, `is_editable`, `edit_flags`).
- `content/public/browser/web_contents.h`: `SetShowingContextMenu`, `NotifyContextMenuClosed`, and `OpenURL`.
- `content/browser/web_contents/web_contents_impl.cc`: `ShowContextMenu` delegation order and renderer state tracking.
- `components/renderer_context_menu/render_view_context_menu_base.cc`: Reference lifecycle for `SetShowingContextMenu` and `NotifyContextMenuClosed`.
- `chrome/browser/renderer_context_menu/render_view_context_menu.cc`: Reference implementation for source-frame-aware `OpenURLParams` construction on context menu link actions.
