# RFC 0002: Native Commands and Context Menus

- Status: Draft
- Date: 2026-11-01

## Summary

AppKit owns application menus, shortcut policy, and context menu presentation. A shared native command layer supplies execution and availability for menus, keyboard shortcuts, toolbar controls, and sidebar actions. The Chromium adapter owns page context, renderer input handling, editing operations, and request-scoped page actions. The design preserves the window ownership and C ABI boundaries in [System Architecture](../architecture/overview.md) and [SDK ABI Specification](../specs/sdk-abi.md).

## Context and Motivation

[BrowserCommand.swift](../../client/macos/Window/BrowserCommand.swift) recognizes Command-S, Command-T, Command-L, Command-W, and Command-R. [ArcWindow.swift](../../client/macos/Window/ArcWindow.swift) consumes those combinations before forwarding other key equivalents to AppKit. [BrowserSessionCoordinator.swift](../../client/macos/Session/BrowserSessionCoordinator.swift) executes commands, while sidebar controls use a separate string dispatch path. The native client does not install its own application menu. [CommandBarView.swift](../../client/macos/CommandBar/CommandBarView.swift) has a narrowly scoped arrow-key monitor that preserves marked-text handling.

[riarc.h](../../sdk/include/riarc.h) declares `RI_CONTEXT_MENU_REQUESTED`, `ri_context_menu_data`, `RI_CAP_CONTEXT_MENU`, and `tab_execute_edit_command`. In [ri_sdk.mm](../../sdk/chromium/ri_sdk.mm), the edit function-table slot is null, the capability bit is unset, and the context menu and keyboard delegates use their upstream defaults. Unhandled context menu requests continue through Chromium's view delegate.

Upstream Chromium on macOS already presents AppKit context menus. Chrome product services own their composition and actions. Client ownership requires command execution, target identities, and window routing to pass through the SDK boundary.

## Detailed Design

### Native Command Layer

Each browser command has a stable native identity, title, default shortcut, execution scope, availability predicate, and handler. Menus, reserved shortcut matching, toolbar buttons, and sidebar actions consult the same command definitions. A future command-bar command provider can use the same definitions without changing the Chromium omnibar service.

Command context distinguishes the application, key browser window, active sidebar item, live tab, focused editor, and a captured context menu target. Application commands such as Quit remain available without an active tab. Back and Forward use retained navigation state; commands for optional SDK services require both the capability and a non-null function pointer. Dispatch returns whether the command executed.

The client installs its application menu after engine readiness. Browser actions target a native command responder associated with the relevant window. Standard editing items use AppKit selectors such as `copy:`, `paste:`, and `undo:` with a nil target so the responder chain selects the focused editor. A native command-bar field editor receives its own editing commands; an attached Chromium content view receives page editing commands. AppKit menu validation supplies browser-command availability. Chromium's Cocoa view enables several editing actions broadly. Accurate availability for page editing requires fresh editor state from the adapter.

The existing application-event adapter continues to handle OS launch intents and to intercept Chrome product commands that could create Chrome windows. Client menu items target client actions. Menu installation preserves AppKit application behavior and the Chromium application/runloop integration.

### Keyboard Routing

Shortcut priority is explicit:

1. System shortcuts and input-method composition retain platform handling.
2. A small set of reserved browser shortcuts, initially the existing five combinations, runs through the native command layer before page dispatch.
3. Other input follows the focused native editor or Chromium content view. Editing shortcuts retain the renderer and AppKit text-system path.
4. Renderer-unhandled key equivalents receive one application-menu fallback through the adapter's keyboard delegate.

The external upstream `RenderWidgetHostViewCocoa::performKeyEquivalent:` forwards eligible events into Chromium and returns success before the renderer's asynchronous response. Menu shortcuts with web content focused therefore need a fallback after the renderer declines the event. The adapter implements the unhandled-keyboard delegate with `skip_if_unhandled` checks, key-window and source-tab validation, and direct application-menu dispatch. It returns the actual handled result. Direct menu dispatch completes the event path once and avoids content-view reinjection. SDK event callbacks retain their asynchronous delivery.

The native window owns reserved shortcut matching. The adapter forwards other combinations through Chromium's keyboard handling. Shortcut normalization explicitly accounts for modifier flags and keyboard layout. Existing modifier equality, case conversion, and repeat behavior require tests before becoming the command layer's matching policy.

The command bar keeps its local, focus-scoped arrow handling. The focused editor handles Escape, Return, arrows, and text editing. Page-defined shortcuts, contenteditable editors, composition, and keyboard lock/fullscreen behavior are acceptance cases for the routing policy.

### Sidebar Context Menus

Sidebar rows use SwiftUI context menus and route selected actions through the native command layer. The captured sidebar item identity is the target, independently of the active page. Right-clicking an inactive row preserves the active page and the row's web contents lifecycle.

The initial menu exposes operations supported by the session model, such as Close Tab and Reload for a live tab. Pinning, moving between spaces, and restoring an anchor URL depend on the persistent product model and become available with those operations. Once sidebar items have persistent identities, their menus retain those identities as model keys. Actions validate target existence again when selected.

### Page Context Menu Requests

The adapter intercepts the external upstream `WebContentsDelegate::HandleContextMenu`, copies the validated context parameters, captures the originating frame and document identity, and creates a monotonically identified request. It returns handled and transfers presentation to the client. The event is delivered asynchronously through the existing SDK event mechanism, with owned staging storage and callback-borrowed strings.

The request retains the tab, profile, callback epoch, originating frame, document generation, context URLs, selection, editing flags, and supported actions. Frame identities and Chromium objects remain adapter-private. The native client copies the presentation data during the callback and shows an AppKit `NSMenu` only if the owning window and content attachment remain valid.

Coordinates require an explicit contract. Upstream context parameters describe coordinates relative to a render view, while the existing SDK specification describes screen coordinates. The adapter converts the anchor to the documented coordinate system, including subframe transformation, AppKit axis direction, and logical points. The client converts that anchor to its presentation view. Using the mouse's later position would misplace delayed or keyboard-triggered menus. Tests cover Retina displays, negative display origins, sidebar layout changes, and out-of-process frames.

The initial page menu includes Back, Forward, Reload, selection Copy, editable Cut/Paste/Undo/Redo/Select All, Copy Link Address, and Open Link in New Tab where supported. Browser commands retain native identities; context-specific engine actions use stable SDK action identities. Media commands, downloads, spelling suggestions, dictionary lookup, Services, and Inspect Element are incremental capabilities. Media actions use explicit media type and availability flags from the adapter.

### C ABI Evolution

The existing tab-scoped editing operation can dispatch a fixed allowlist of standard commands through Chromium's editing APIs. Keyboard and application-menu edits act on the focused editor. Page context actions validate their captured frame and document; a changed target cancels the action.

The context menu boundary needs request-scoped execution and completion in addition to the existing event:

- Presentation data identifies the request, tab, generation, anchor, context kind, display fields, and supported actions.
- Execution selects an allowed action from that request and, for navigation, a client-approved destination disposition.
- Completion dismisses a request after action selection, Escape, click-away, inability to present, or client teardown.
- Invalidation closes a presented native menu when navigation, frame destruction, tab detachment/closure, profile teardown, or callback replacement invalidates its target.

New payloads carry `struct_size`. The published `ri_context_menu_data` has a fixed layout. Extending it requires a separately sized payload/event extension or a new API version. Existing function-table slots retain their offsets; clients validate the advertised table size before reading appended optional operations. The payload layout and function signatures remain design decisions for the implementation stage.

Context actions keep source-frame, referrer, initiator, and profile semantics inside the adapter. `tab_create` accepts a profile and URL; context navigation also needs the retained source navigation parameters. The adapter creates or navigates SDK-owned contents with those parameters, and the client controls foreground/background placement. One ownership handoff delivers each created tab to the client exactly once. The existing `OpenURLFromTab` implementation accepts current-tab dispositions; new-tab context navigation requires an additional adapter path.

Copy Link Address uses upstream's unfiltered link value. Navigation uses the validated link URL and retained source parameters. Selection Copy delegates to Chromium's editing implementation to retain selection and clipboard behavior.

### Request Lifetimes and Menu Tracking

A request transitions from pending presentation to tracking, then to executed, cancelled, or invalidated. Execution is accepted at most once. Unknown requests and closed handles return defined status codes; stale generation tokens produce cancellation. Each request owns separate state.

The adapter maintains the external upstream `SetShowingContextMenu` and `NotifyContextMenuClosed` lifecycle, including the interval before asynchronous presentation. Every terminal path retires state and completes renderer notification while the relevant contents remain live. The adapter also releases requests on event suppression, callback replacement, and tab closure.

AppKit menu tracking permits nested runloop work. An action retains stable identifiers and copied display values. After tracking returns, native code revalidates the request and target. Navigation, renderer termination, frame replacement, or client shutdown cancels tracking and invalidates the action. Menu construction and command validation read in-memory state; disk and network work runs asynchronously.

## Delivery and Validation

1. Introduce the native command definitions, browser command responder, application menus, and shared availability checks. Migrate the five existing shortcuts and sidebar button dispatch. Verify both menu clicks and shortcuts with native text and web content focused; include the minimal unhandled-keyboard bridge needed for that acceptance.
2. Add sidebar row menus with captured target identities and supported session operations. Verify inactive-row actions without activating the wrong tab.
3. Finalize request-scoped ABI compatibility, implement basic page menu requests and edit commands, and add SDK-owned link navigation. Advertise `RI_CAP_CONTEXT_MENU` only with a coherent request lifecycle and executable initial actions.
4. Extend Find, Zoom, Inspect, media, downloads, and spelling as their SDK operations become available. Add configurable shortcuts only after command identities and conflict policy are established.

Contract tests cover borrowed payload copying, unsupported capabilities, wrong-thread calls, invalid handles, stale requests, single execution, cancellation, iframe replacement, profile isolation, and exactly one new-tab ownership handoff. Native integration checks cover focus routing, menu/shortcut parity, renderer-unhandled fallback, no duplicate dispatch, IME composition, non-US layouts, page shortcut handling, mouse and keyboard context menu anchors, and cancellation during menu tracking. Host diagnostics verify that menu actions create no Chrome-owned top-level windows. Both pinned engine versions run the same client and contract fixtures.

## Drawbacks and Invariants

Client-owned page menus require explicit support for platform features that Chrome's full context menu already provides. The initial scope is intentionally bounded by implemented engine operations. Command availability for browser navigation can use retained native state; accurate page editing state needs separate engine support. Request-scoped actions add ABI surface but prevent a menu snapshot from becoming an unchecked operation on a later document.

## Alternatives Considered

Reusing Chrome's complete context menu preserves many page features and imports Chrome product composition and browser-window routing. The adapter can reuse selected operations while the client owns menu composition.

A generic export of Chromium's menu tree would reduce native composition work but would still require opaque request-scoped action identities, lifecycle handling, and interception of Chrome window actions. The basic context model offers tighter product control; a generic model can be reconsidered if broad spelling, extension, or platform menu integration becomes a requirement.

A global key monitor centralizes shortcut matching ahead of responder and renderer handling, requiring separate focus and composition logic. JavaScript menu and clipboard implementations also require separate editing and lifecycle handling. AppKit action dispatch and Chromium editing APIs retain those existing platform behaviors.

## Upstream References

The following are external upstream source references, inspected in the pinned Chromium 155.0.8059.84 tree:

- `content/public/browser/web_contents_delegate.h`: Context menu interception and pre-renderer/unhandled keyboard delegates.
- `content/public/browser/context_menu_params.h` and `third_party/blink/public/common/context_menu_data/untrustworthy_context_menu_params.h`: Validated context parameters, frame metadata, anchor coordinates, and copy-only link data.
- `content/public/browser/web_contents.h`: Standard editing operations and context menu lifecycle notification.
- `content/browser/web_contents/web_contents_impl.cc`: Context menu interception order and renderer notification.
- `content/app_shim_remote_cocoa/render_widget_host_view_cocoa.mm`: Key equivalent dispatch, editing selectors, and menu validation.
- `content/shell/browser/shell_platform_delegate_mac.mm`: Application-menu fallback for renderer-unhandled keyboard events.
- `ui/views/controls/webview/unhandled_keyboard_event_handler_mac.mm`: Redispatch through a Views-owned window host.
- `chrome/browser/ui/views/tab_contents/chrome_web_contents_view_delegate_views_mac.mm`: Native context menu construction and asynchronous clipboard availability.
- `chrome/browser/ui/cocoa/renderer_context_menu/render_view_context_menu_mac.mm`: Chrome's macOS menu integration and text services.
- `components/renderer_context_menu/render_view_context_menu_base.cc`: Menu shown/closed lifecycle.
- `chrome/browser/renderer_context_menu/render_view_context_menu.cc`: Editing and source-aware context navigation behavior.

Apple AppKit references are `NSMenu`, `NSMenuItem`, `NSMenuItemValidation`, `NSResponder`, and the Cocoa Event Handling Guide's key event and responder-chain sections.
