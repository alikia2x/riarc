# RFC 0002: Native Command System and Keyboard Routing

- Status: Draft
- Date: 2026-11-03

## Summary

This RFC specifies a unified native command registry, AppKit application menu installation, and a deterministic keyboard and editing dispatch pipeline across the native client and the embedded Chromium engine. AppKit owns the application menu bar, shortcut registration, and responder-chain validation. The Chromium adapter bridges unhandled renderer key equivalents back to the application menu and executes standard editing actions on focused web content. The boundary preserves the window ownership and C ABI rules in [System Architecture](../architecture/overview.md) and [SDK ABI Specification](../specs/sdk-abi.md).

## Context and Motivation

In [BrowserCommand.swift](../../client/macos/Window/BrowserCommand.swift), the client defines a flat enum matching five hardcoded Command key equivalents (`Cmd+S`, `Cmd+T`, `Cmd+L`, `Cmd+W`, `Cmd+R`). [ArcWindow.swift](../../client/macos/Window/ArcWindow.swift) intercepts those five combinations in `performKeyEquivalent(with:)` before forwarding other events to AppKit. [BrowserSessionCoordinator.swift](../../client/macos/Session/BrowserSessionCoordinator.swift) executes `BrowserCommand` cases while sidebar toolbar buttons route through a separate string-based `sidebarAction(_:)` method. [CommandBarView.swift](../../client/macos/CommandBar/CommandBarView.swift) installs a local `.keyDown` event monitor to route vertical arrow keys while preserving input-method marked text.

This arrangement has four structural limitations:

1. No application menu bar: The native client does not install an AppKit `NSApplication.mainMenu`. Users cannot discover shortcuts in the macOS menu bar, invoke browser commands from menus, or route standard editing selectors (`copy:`, `paste:`, `cut:`, `undo:`, `redo:`, `selectAll:`) through the Cocoa responder chain when switching focus between the command bar's `NSTextView` field editor and an attached Chromium web view.
2. Fragmented dispatch and validation: Keyboard shortcuts, sidebar buttons, and menu items lack a single command descriptor with shared availability predicates (such as checking `canGoBack`, `canGoForward`, or active tab existence).
3. Asynchronous renderer key routing: When web content owns focus, the external upstream `RenderWidgetHostViewCocoa::performKeyEquivalent:` forwards non-reserved key equivalents into the Chromium renderer process and returns `YES` synchronously before the renderer evaluates the event. If the page does not consume the shortcut, the key event is dropped unless the embedder implements `WebContentsDelegate::HandleKeyboardEvent` to redispatch the unhandled event to `NSApplication.mainMenu`.
4. Unwired tab editing ABI: [riarc.h](../../sdk/include/riarc.h) declares `tab_execute_edit_command` in `ri_api_v2`, but [ri_sdk.mm](../../sdk/chromium/ri_sdk.mm) leaves the function pointer slot null. Programmatic editing commands dispatched outside the Cocoa responder chain have no execution path into `content::WebContents`.

Page-originated context menu requests (`RI_CONTEXT_MENU_REQUESTED`), coordinate conversion, and request-scoped page actions are specified separately in [RFC 0003: Page Context Menus and Request Lifecycle](0003-page-context-menus.md).

## Detailed Design

### Chromium Adapter Integration

The adapter in [ri_sdk.mm](../../sdk/chromium/ri_sdk.mm) integrates with Chromium's keyboard and editing hooks on `Tab` (`content::WebContentsDelegate`):

1. Pre-renderer keyboard hook (`PreHandleKeyboardEvent`):
   - `Tab::PreHandleKeyboardEvent(content::WebContents *source, const input::NativeWebKeyboardEvent &event)` returns `content::KeyboardEventProcessingResult::NOT_HANDLED`.
   - Reserved browser shortcuts are intercepted earlier at the `ArcWindow` boundary before reaching `RenderWidgetHostViewCocoa`, keeping shortcut policy in the native client rather than duplicating key tables in C++.

2. Unhandled renderer keyboard fallback (`HandleKeyboardEvent`):
   - When the renderer declines a key event, Chromium invokes `Tab::HandleKeyboardEvent(content::WebContents *source, const input::NativeWebKeyboardEvent &event)` on the UI thread.
   - The adapter ignores events where `event.skip_if_unhandled` is true, where `event.os_event` is null, or where the native `NSEvent` type is not `NSEventTypeKeyDown`.
   - The adapter verifies that `source->GetNativeView().GetNativeNSView().window` is the current `NSApp.keyWindow`.
   - To avoid recursive reinjection into `ArcWindow.performKeyEquivalent(with:)` and `RenderWidgetHostViewCocoa`, the adapter dispatches directly to `[NSApp.mainMenu performKeyEquivalent:os_event.Get()]` and returns whether the application menu handled the event.

3. Tab editing execution (`tab_execute_edit_command`):
   - `Tab` maps a fixed allowlist of case-sensitive ASCII command strings to the external upstream `content::WebContents` editing methods on the active frame:
     - `"Undo"` -> `contents_->Undo()`
     - `"Redo"` -> `contents_->Redo()`
     - `"Cut"` -> `contents_->Cut()`
     - `"Copy"` -> `contents_->Copy()`
     - `"Paste"` -> `contents_->Paste()`
     - `"PasteAndMatchStyle"` -> `contents_->PasteAndMatchStyle()`
     - `"Delete"` -> `contents_->Delete()`
     - `"SelectAll"` -> `contents_->SelectAll()`
     - `"Unselect"` -> `contents_->CollapseSelection()`
   - Any unrecognized command string returns `RI_INVALID_ARGUMENT`. Calling on a tab whose primary main frame is not live returns `RI_NOT_READY`.

4. Application command isolation:
   - [ri_application_events.mm](../../sdk/chromium/ri_application_events.mm) continues to intercept `AppController` Chrome command IDs via `HandleApplicationCommand` so stock Chrome menu wiring can never open a Chrome browser window. Once the client installs its own `NSApplication.mainMenu`, menu items target native client responders directly rather than `AppController`.

### C ABI Boundary

No struct layout changes are required in [riarc.h](../../sdk/include/riarc.h) for command routing and editing. The existing `tab_execute_edit_command` slot in `ri_api_v2` is populated and its contract is formalized:

```c
/* Dispatches a standard editing command to the focused frame in tab.
 * Supported commands: "Undo", "Redo", "Cut", "Copy", "Paste",
 * "PasteAndMatchStyle", "Delete", "SelectAll", "Unselect".
 */
ri_status (*tab_execute_edit_command)(ri_handle tab, const char *command);
```

Return code semantics for `tab_execute_edit_command`:
- `RI_OK`: The command was valid and dispatched to the live `WebContents`.
- `RI_WRONG_THREAD`: Invoked outside the main AppKit / Chromium UI thread.
- `RI_INVALID_HANDLE`: `tab` does not name an open tab handle.
- `RI_INVALID_ARGUMENT`: `command` is null or not in the supported allowlist.
- `RI_NOT_READY`: The tab's renderer frame is not live.

### Native Client Integration

#### 1. Command Descriptors and Scope

[BrowserCommand.swift](../../client/macos/Window/BrowserCommand.swift) is expanded from a key-matching enum into a structured command model used by the menu bar, keyboard shortcuts, and sidebar controls:

| Command Case | Menu Title | Default Key Equivalent | Scope | Availability Rule |
|---|---|---|---|---|
| `.newTab` | New Tab | `Cmd+T` | Window | Profile is ready |
| `.editLocation` | Open Location... | `Cmd+L` | Window | Active tab exists and profile is ready |
| `.closeTab` | Close Tab | `Cmd+W` | Tab / Window | Active tab exists (or command bar is open) |
| `.reload` | Reload Page | `Cmd+R` | Tab | Active tab exists |
| `.reloadIgnoringCache` | Force Reload Page | `Cmd+Shift+R` | Tab | Active tab exists |
| `.stop` | Stop Loading | `Cmd+.` | Tab | Active tab exists and `isLoading == true` |
| `.back` | Back | `Cmd+[` | Tab | Active tab exists and `canGoBack == true` |
| `.forward` | Forward | `Cmd+]` | Tab | Active tab exists and `canGoForward == true` |
| `.toggleSidebar` | Toggle Sidebar | `Cmd+S` | Window | Window is visible |
| `.selectNextTab` | Select Next Tab | `Ctrl+Tab` / `Cmd+Option+Right` | Window | Tab count > 1 |
| `.selectPreviousTab` | Select Previous Tab | `Ctrl+Shift+Tab` / `Cmd+Option+Left` | Window | Tab count > 1 |
| `.quit` | Quit RiArc | `Cmd+Q` | Application | Always enabled |

Sidebar toolbar buttons and sidebar row context menus (such as closing or reloading a specific tab by `ri_handle`) invoke the coordinator through typed `BrowserCommand` values parameterized with an optional target `ri_handle` (defaulting to the active tab), replacing the string-typed `sidebarAction(_:)` switch in [BrowserSessionCoordinator.swift](../../client/macos/Session/BrowserSessionCoordinator.swift).

#### 2. Deterministic Keyboard Routing Pipeline

Every key equivalent and key-down event follows a four-stage priority pipeline:

1. Input Method (IME) Composition Gate:
   - If the window's first responder is an `NSTextInputClient` (either the command bar's field editor `NSTextView` or Chromium's `RenderWidgetHostViewCocoa`) and `hasMarkedText()` is `true`, key events (including Escape, Return, and arrows) pass directly to the input method without browser interception.

2. Modal Overlay Gate (`CommandBarView`):
   - While `CommandBarView` is visible (`!isHidden`) and owns focus:
     - Unmodified `Up` (`keyCode == 126`), `Down` (`keyCode == 125`), `Return`, and `Escape` are consumed locally by `CommandBarView` to navigate suggestions, submit, or dismiss.
     - `Cmd+W` dismisses the command bar or closes the active tab according to window policy.
     - Standard editing shortcuts (`Cmd+A`, `Cmd+C`, `Cmd+V`, `Cmd+X`, `Cmd+Z`, `Cmd+Shift+Z`) route through the responder chain to the field editor `NSTextView`.

3. Reserved Browser Shortcut Gate (`ArcWindow.performKeyEquivalent`):
   - Reserved window/navigation shortcuts (`Cmd+S`, `Cmd+T`, `Cmd+L`, `Cmd+W`, `Cmd+R`, `Cmd+Shift+R`, `Cmd+[`, `Cmd+]`, `Ctrl+Tab`, `Ctrl+Shift+Tab`) are matched in `ArcWindow.performKeyEquivalent(with:)` using normalized device-independent modifier flags (`.command`, `.shift`, `.option`, `.control`) and `charactersIgnoringModifiers`.
   - Matching commands execute immediately via `WindowCommandDelegate` and return `true`, preventing web pages from hijacking core tab or window controls.

4. Focused View & Renderer Fallback Gate:
   - Non-reserved key equivalents pass to `super.performKeyEquivalent(with: event)`.
   - When `RenderWidgetHostViewCocoa` is first responder, it forwards the key equivalent to the Blink renderer.
   - Standard editing selectors in the Edit menu (`undo:`, `redo:`, `cut:`, `copy:`, `paste:`, `pasteAsPlainText:`, `delete:`, `selectAll:`) use a `nil` target in `NSMenuItem` so AppKit dispatches them down the responder chain to either `NSTextView` (when the command bar is focused) or `RenderWidgetHostViewCocoa` (when web content is focused).
   - If the renderer does not consume a non-reserved key equivalent, `Tab::HandleKeyboardEvent` forwards the event once to `[NSApp.mainMenu performKeyEquivalent:]`.

#### 3. Application Menu Installation and Validation

The client installs `NSApplication.shared.mainMenu` during coordinator startup once the engine is ready:
- Application Menu: About RiArc, Hide RiArc (`Cmd+H`), Hide Others (`Cmd+Option+H`), Show All, Quit RiArc (`Cmd+Q`).
- File Menu: New Tab (`Cmd+T`), Open Location... (`Cmd+L`), Close Tab (`Cmd+W`).
- Edit Menu: Undo (`Cmd+Z`), Redo (`Cmd+Shift+Z`), Cut (`Cmd+X`), Copy (`Cmd+C`), Paste (`Cmd+V`), Paste and Match Style (`Cmd+Option+Shift+V`), Delete, Select All (`Cmd+A`).
- View Menu: Toggle Sidebar (`Cmd+S`), Stop (`Cmd+.`), Reload Page (`Cmd+R`), Force Reload Page (`Cmd+Shift+R`).
- History Menu: Back (`Cmd+[`), Forward (`Cmd+]`).
- Window Menu: Minimize (`Cmd+M`), Zoom, Select Next Tab (`Ctrl+Tab`), Select Previous Tab (`Ctrl+Shift+Tab`).

`BrowserSessionCoordinator` conforms to `NSMenuItemValidation` and validates browser command menu items using the availability predicates in the table above.

## Drawbacks and Invariants

- Direct menu fallback invariant: `Tab::HandleKeyboardEvent` must call `[NSApp.mainMenu performKeyEquivalent:]` rather than `[window performKeyEquivalent:]`. Sending an unhandled event back to `NSWindow` re-enters `RenderWidgetHostViewCocoa::performKeyEquivalent:`, creating an infinite asynchronous dispatch loop between the browser and renderer processes.
- IME preservation invariant: Shortcut matching in both `ArcWindow` and `CommandBarView` must never consume key events while the active `NSTextInputClient` reports `hasMarkedText() == true`.
- Nil-targeted edit actions: Standard Edit menu items must keep `target == nil` so AppKit routes them to the active first responder (`NSTextView` in the command bar vs. `RenderWidgetHostViewCocoa` in the web stage). `tab_execute_edit_command` is reserved for explicit tab-targeted API calls and context menu actions.
- Zero Chrome window invariant: Neither menu item selection nor unhandled keyboard fallback may instantiate a Chromium `Browser` or `BrowserView` instance; `GlobalBrowserCollection` count remains zero.

## Alternatives Considered

- Intercepting all shortcuts in a global `NSEvent` local monitor: Rejected because a pre-responder monitor bypasses AppKit menu highlighting, breaks standard responder-chain `validateMenuItem:` queries, and requires manually reconstructing IME composition state across both native text views and remote Cocoa web views.
- Letting Chromium own all shortcuts first and handling `Cmd+T` / `Cmd+W` only in `HandleKeyboardEvent`: Rejected because a hung or slow renderer process would block tab closure (`Cmd+W`) and command bar summoning (`Cmd+T`), violating native shell responsiveness.
- Reusing Chromium's `BrowserCommandController` and `AppController` main menu: Rejected because Chromium's menu controller binds directly to `Browser*` windows and Chrome profile services, violating RiArc's window ownership inversion.

## Upstream References

The following are external upstream source references in the pinned Chromium 155.0.8059.84 tree:

- `content/public/browser/web_contents_delegate.h`: `PreHandleKeyboardEvent` and `HandleKeyboardEvent` delegate contracts.
- `content/public/browser/web_contents.h`: `Undo`, `Redo`, `Cut`, `Copy`, `Paste`, `PasteAndMatchStyle`, `Delete`, `SelectAll`, and `CollapseSelection`.
- `content/app_shim_remote_cocoa/render_widget_host_view_cocoa.mm`: `performKeyEquivalent:`, `keyDown:`, `NSTextInputClient` marked-text handling, and responder-chain editing selectors.
- `content/shell/browser/shell_platform_delegate_mac.mm`: Reference pattern for dispatching unhandled renderer keyboard events to `NSApp.mainMenu` when `skip_if_unhandled` is false.
- `chrome/browser/app_controller_mac.mm`: Host `NSApplication` delegate command interception seams patched by `0001-browser-host-integration.patch`.
