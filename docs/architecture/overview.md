# Architecture and Subsystem Design

This document details the architectural foundation of RiArc, explaining how Chromium is embedded, how the C ABI boundary is maintained, and how the native AppKit client communicates with the browser host.

## System Topology

Standard Chromium embeds custom UI inside views::Widget and BrowserView, requiring extensive modifications to Chromium's C++ UI code.

RiArc employs a native host architecture with an embedded Chromium engine:
- Primary Application Ownership: `Riarc.app` is the top-level macOS application bundle. Its executable is the Swift client, which owns `main()`, `NSApplication`, `NSWindow` hierarchies, menu bar routing, Dock presence, and TCC security permissions.
- Embedded Engine Runtime: Chromium Framework and its sandboxed helper processes are hosted inside `Contents/Frameworks` and loaded by the client executable at launch. Chromium serves as a headless provider of WebContents views and browser services (networking, profiles, storage partitions, GPU rendering).
- RunLoop Fusion: Chromium's `BrowserCrApplication` conforms to `CrAppProtocol` and `CrAppControlProtocol`, attaching `base::MessagePumpApple` to AppKit's `CFRunLoop` (`kCFRunLoopCommonModes`).
- Strict C ABI Boundary: All communication between the native client and the embedded Chromium engine passes through `sdk/include/riarc.h`. The native client includes zero Chromium headers.

## Public C ABI Boundary (sdk/include/riarc.h)

To decouple the client entirely from Chromium build tools and upstream C++ changes:
1. Zero header contamination: The native client never includes Chromium headers (`base/`, `content/`, `chrome/`).
2. Opaque 64-bit handles: Profiles and tabs are represented as `ri_handle` values (monotonically increasing 64-bit integers). Handles are unique across the process lifetime and are never recycled.
3. Shared header contract: Native clients and the embedded Chromium SDK compile against the same `sdk/include/riarc.h` in lockstep; rebuild both whenever the C interface changes.
4. Borrowed data in callbacks: Event strings and payloads are borrowed and valid only for the duration of the callback invocation. The client copies data if needed beyond the callback stack.
5. Engine Lifecycle Functions:
   - `ri_engine_run(config)`: Starts the embedded engine from the client executable's `main()`. Blocks for the browser lifetime.
   - The `ri_engine_config` callback `on_engine_ready` delivers the versioned function table once browser services are available.
   - The `ri_engine_config` callback `on_engine_shutdown` runs before SDK teardown on exit.
   - `ri_get_api_versioned(version)`: Returns the versioned function table (`ri_api_v2`).

## Chromium Engine Integration

### Lifecycle and RunLoop

- Initialization: The client executable invokes `ri_engine_run(&config)` from `main()`. Chromium initializes without opening default browser windows (`--no-startup-window`).
- Message Pump: `base::MessagePumpApple` processes Chromium tasks directly on the main AppKit runloop, preventing event starvation while preserving native Cocoa event dispatching.
- Ready callback: `on_engine_ready` runs inside `ChromeBrowserMainExtraParts::PostBrowserStart`, where the client builds its windows.
- Teardown: `on_engine_shutdown` runs in `PostMainMessageLoopRun`, then the SDK releases profile leases, clears active tab allocations, and returns from `ri_engine_run`.

### Content Hosting (ri_sdk.mm)

- Each tab encapsulates a `content::WebContents`.
- The web view is obtained via `contents->GetNativeView().GetNativeNSView()`.
- Calling `tab_attach(handle, parent_nsview)` reparents the view into the client display stage.
- The adapter guarantees that `WasShown()` on the renderer host is synchronized with the outer Cocoa view's visibility state.

### Native Sidebar

- `SidebarContainerView` owns one persistent `NSHostingView<SidebarView>`. SwiftUI renders the toolbar, location capsule, new-tab action, and tab list. Native traffic-light buttons remain in `TrafficLightHostView` above the hosting view.
- `SidebarViewModel` publishes a single snapshot containing tab handles, titles, favicons, active selection, and location state. SwiftUI view identity follows tab handles; array positions are resolved only when routing an action to `BrowserSessionCoordinator`.
- SwiftUI owns tab insertion/removal transitions, list reordering, and hover backgrounds. The AppKit container owns edge tracking, floating/docked presentation, and the resize handle. Appearance propagates from the window into the SwiftUI environment.
- Drag providers carry a process-local session token. The model checks the token and current handles before accepting an asynchronous drop. Closing a dragged tab or cancelling a session invalidates pending callbacks.
- `CommandBarView` owns a persistent `NSHostingView<CommandBarContent>` over an AppKit `NSVisualEffectView` glass panel. SwiftUI renders the input, candidate rows, scrolling, selection backgrounds, and translucent tint; AppKit owns the panel's rounded backdrop, shadow, top-center anchor at one third of the content viewport height, focus, and dismissal. The docked sidebar reveals the shared window backdrop; its floating surface uses the same window material and tint.
- `FaviconStore` keeps decoded favicons and page-to-icon associations for the active profile. Live tab events populate it synchronously; command-bar rows resolve missing icons through the SDK's profile favicon query without starting a page load. Pages that share an icon URL share one decoded image, and stale query results are rejected by request, page, tab, and revision identity.
- SwiftUI view creation and updates do not create, attach, detach, or destroy Chromium contents. The coordinator owns those operations; changing the sidebar snapshot preserves the window and content stage hierarchies.

### Profiles and Storage Isolation

- Profiles are managed via Chromium's ProfileManager.
- Calling `profile_open("name", &handle)` binds an on-disk profile located under `--user-data-dir`.
- Storage partitions (Cookies, LocalStorage, IndexedDB, Cache) are isolated per profile.
- Multiple spaces belonging to the same profile share the underlying Profile instance, enabling shared login sessions across distinct workspace contexts.

## Threading Model and Event Dispatch

- Main thread invariant: All SDK API functions and event callbacks must execute on the AppKit main / Chromium UI thread. Calls from secondary threads return `RI_WRONG_THREAD`.
- Asynchronous event delivery: Events are posted to the thread message loop and are never invoked synchronously inside the originating API call.
- Callback epochs: To avoid delivering stale callbacks after client teardown or tab closure, the engine tracks a monotonic callback epoch. Closing a tab or deregistering the event handler immediately invalidates pending queued tasks for that handle.
- Isolated-world JavaScript: The `tab_evaluate_javascript` interface runs within an isolated script world, preventing web scripts from polluting or tampering with client evaluation contexts.

## Upgrade Acceptance Strategy

The defining architectural metric of this project is kernel upgrade resilience:
- When upgrading Chromium (e.g. from version N to N+1), necessary adaptations (adjusting for renamed upstream internal APIs or parameter changes) must occur strictly inside `sdk/chromium/` and the reviewed patches in `patches/chromium/`.
- The public header `sdk/include/riarc.h` and the native client code must remain identical.
- The verification script `scripts/verify-sdk-upgrade.sh` enforces this constraint by compiling both versions against the same client binary and the same contract run.
