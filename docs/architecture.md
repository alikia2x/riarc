# Architecture and Subsystem Design

This document details the architectural foundation of riarc, explaining how Chromium is embedded, how the C ABI boundary is maintained, and how the native AppKit client communicates with the browser host.

## System Topology and Inversion of Control

Standard Chromium embeds custom UI inside views::Widget and BrowserView, requiring extensive modifications to Chromium's C++ UI code.

riarc employs an inversion of control pattern:
- Chromium's browser process initializes headless with `--no-startup-window`.
- The application event loop is kept alive using Chromium's `ScopedKeepAlive`.
- Once browser startup completes, Chromium loads the independent native client dylib (e.g. `libRiarcSample.dylib`) via `dlopen`.
- The client receives a stable C function table (`ri_api_v2`) and owns the top-level NSWindow, view hierarchy, and animation loops.
- Chromium serves strictly as a provider of WebContents instances and browser background services (Network, Storage, Renderers).

## Public C ABI Boundary (sdk/include/riarc.h)

To decouple the client entirely from Chromium build tools and upstream C++ changes:
1. Zero header contamination: The native client never includes Chromium headers (`base/`, `content/`, `chrome/`).
2. Opaque 64-bit handles: Profiles and tabs are represented as `ri_handle` values (monotonically increasing 64-bit integers). Handles are unique across the process lifetime and are never recycled.
3. Struct size versioning: All structs exchange a `struct_size` field to preserve prefix compatibility across ABI iterations.
4. Borrowed data in callbacks: Event strings and payloads are borrowed and valid only for the duration of the callback invocation. The client copies data if needed beyond the callback stack.

## Chromium Host Integration

### Startup Injection (ri_chrome_main_extra_parts.mm)

Startup integration hooks into Chromium using ChromeBrowserMainExtraParts:
- PreEarlyInitialization: Checks for the `--riarc-client` command line switch. Appends `--no-startup-window`, `--no-first-run`, and `--no-default-browser-check`.
- PreBrowserStart: Instantiates a `ScopedKeepAlive(KeepAliveOrigin::APP_CONTROLLER)` to prevent Chromium from terminating when zero windows exist.
- PostBrowserStart: Dynamically loads the native client library via `dlopen`, resolves `riarc_client_start_v2`, and passes `ri_get_api_versioned(RI_API_VERSION_2)`.
- PostMainMessageLoopRun: Invokes `riarc_client_stop` and shuts down SDK resources. The client dylib is deliberately not unloaded via `dlclose` because Objective-C runtime class registrations persist for the process lifetime.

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
- When upgrading Chromium (e.g. from version N to N+1), necessary adaptations (adjusting for renamed upstream internal APIs or parameter changes) must occur strictly inside `sdk/chromium/`.
- The public header `sdk/include/riarc.h`, the native client code, and the Python test harness must remain identical.
- The verification script `scripts/verify-sdk-upgrade.sh` enforces this constraint by compiling both versions and verifying identical source hashes for all upper-layer code.
