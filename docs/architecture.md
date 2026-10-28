# riarc Architecture & Subsystem Design

This document details the architectural foundation of **riarc**, explaining how Chromium is embedded, how the pure C ABI boundary is maintained, and how the native AppKit client communicates with the browser host.

---

## 1. System Topology & Inversion of Control

Standard Chromium embeds custom UI inside `views::Widget` and `BrowserView`, forcing developers to fork and patch massive parts of Chromium's C++ UI layer.

**riarc** employs an **Inversion of Control (ADK) pattern**:
* Chromium's browser process initializes headless with `--no-startup-window`.
* The standard application event loop is kept alive via Chromium's `ScopedKeepAlive`.
* Once browser startup completes, Chromium loads the independent native client dylib (`libRiarcSample.dylib` or production AppKit framework) via `dlopen`.
* The client receives a stable C function table (`ri_api_v1`) and owns the top-level `NSWindow`, view hierarchy, and animation loops.
* Chromium serves strictly as a provider of `WebContents` instances and browser background services (Network, Storage, Renderers).

```
                      ┌────────────────────────────────────────┐
                      │        AppKit Native Client            │
                      │  (NSWindow, Sidebar, Spaces, Pins)     │
                      └───────────────────┬────────────────────┘
                                          │
                                          │ Versioned C ABI (riarc.h)
                                          │ Monotonic Handles & Events
                                          ▼
                      ┌────────────────────────────────────────┐
                      │          Riarc SDK Adapter             │
                      │       (ri_sdk.mm, WebContents)         │
                      └───────────────────┬────────────────────┘
                                          │
                      ┌───────────────────▼────────────────────┐
                      │             Chromium Host              │
                      │ (ProfileManager, RenderProcessHost)    │
                      └────────────────────────────────────────┘
```

---

## 2. Public C ABI Boundary (`sdk/include/riarc.h`)

To decouple the client entirely from Chromium build tools and upstream C++ changes:
1. **Zero Header Contamination**: The native client never includes Chromium headers (`base/`, `content/`, `chrome/`).
2. **Opaque 64-Bit Handles**: Profiles and Tabs are represented as `ri_handle` values (monotonically increasing 64-bit integers). Handles are unique across the process lifetime and are never recycled.
3. **Struct Size Versioning**: All structs exchange a `struct_size` field to preserve prefix compatibility across ABI iterations.
4. **Borrowed Data in Callbacks**: Event strings and payloads are borrowed and valid only for the duration of the callback invocation. The client must copy strings if needed beyond the callback stack.

---

## 3. Chromium Host Integration

### 3.1 Startup Injection (`ri_chrome_main_extra_parts.mm`)
We hook into Chromium's startup pipeline using `ChromeBrowserMainExtraParts`:
* **`PreEarlyInitialization`**: Checks for the `--riarc-client` command line switch. Appends `--no-startup-window`, `--no-first-run`, and `--no-default-browser-check`.
* **`PreBrowserStart`**: Instantiates a `ScopedKeepAlive(KeepAliveOrigin::APP_CONTROLLER)` to prevent Chromium from terminating when zero windows exist.
* **`PostBrowserStart`**: Dynamically loads the native client library via `dlopen`, resolves `riarc_client_start`, and passes `ri_get_api(RI_API_VERSION)`.
* **`PostMainMessageLoopRun`**: Invokes `riarc_client_stop` and shuts down SDK resources. The client dylib is deliberately not unloaded via `dlclose` because Objective-C runtime class registrations persist for the process lifetime.

### 3.2 Content Hosting (`ri_sdk.mm`)
* Each tab encapsulates a `content::WebContents`.
* The web view is obtained via `contents->GetNativeView().GetNativeNSView()`.
* Calling `tab_attach(handle, parent_nsview)` reparents the view into the client's display stage.
* The adapter guarantees that `WasShown()` on the renderer host is synchronized with the outer Cocoa view's visibility state.

### 3.3 Profiles & Storage Isolation
* Profiles are managed via Chromium's `ProfileManager`.
* Calling `profile_open("name", &handle)` binds an on-disk profile located under `--user-data-dir`.
* Storage partitions (Cookies, LocalStorage, IndexedDB, Cache) are isolated per profile.
* Multiple spaces belonging to the same profile share the underlying `Profile` instance, allowing shared login sessions across distinct workspace contexts.

---

## 4. Threading Model & Event Dispatch

* **Main Thread Invariant**: All SDK API functions and event callbacks must execute on the AppKit main / Chromium UI thread. Calls from secondary threads return `RI_WRONG_THREAD`.
* **Asynchronous Event Delivery**: Events are posted to the thread message loop and are never invoked synchronously inside the originating API call.
* **Callback Epochs**: To avoid delivering stale callbacks after client teardown or tab closure, the engine tracks a monotonic callback epoch. Closing a tab or deregistering the event handler immediately invalidates pending queued tasks for that handle.
* **Isolated-World JavaScript**: The `tab_evaluate_javascript` interface runs within an isolated script world, preventing web scripts from polluting or tampering with client evaluation contexts.

---

## 5. Upgrade Acceptance Strategy

The defining architectural metric of this project is **Kernel Upgrade Resilience**:
* When upgrading Chromium (e.g. from version `N` to `N+1`), any necessary adaptations (adjusting for renamed upstream internal APIs or parameter changes) MUST occur strictly inside `sdk/chromium/`.
* The public header `sdk/include/riarc.h`, the native client code, and the Python test harness MUST remain 100% byte-for-byte identical.
* The verification script `scripts/verify-sdk-upgrade.sh` enforces this constraint by compiling both versions and verifying identical source hashes for all upper-layer code.
