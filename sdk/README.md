# Riarc Chromium SDK

This module builds **inside stock Chromium** and exposes a lightweight, versioned C ABI to an independently built native AppKit client dylib. There is no CEF, WKWebView, Electron, or dependency on proprietary browser binary frameworks.

The public interface is defined in `include/riarc.h`. The client receives a versioned function table and never links against Chromium C++ headers or libraries.

---

## Architecture & Startup Flow

`chromium/ri_chrome_main_extra_parts.mm` integrates into Chromium's browser-process startup pipeline:
1. **PreEarlyInitialization**: Checks for `--riarc-client=/path/to/client.dylib`. When active, appends `--no-startup-window`, `--no-first-run`, and `--no-default-browser-check`.
2. **PreBrowserStart**: Instantiates a `ScopedKeepAlive(KeepAliveOrigin::APP_CONTROLLER)` to keep Chromium's event loop running even with zero browser windows open.
3. **PostBrowserStart**: Dynamically loads the client library using `dlopen`, resolves `riarc_client_start`, and passes `ri_get_api(RI_API_VERSION)`.
4. **PostMainMessageLoopRun**: Calls `riarc_client_stop` and shuts down SDK resources. The client dylib is deliberately not unloaded via `dlclose` because registered Objective-C classes persist for the process lifetime.

---

## Current Capability Boundary (ABI v1)

The v1 implementation provides:
- **Isolated Chrome Profiles**: Persistent profile instances mapped to subdirectories under `--user-data-dir`.
- **Native Content Views**: Direct hosting of Chromium `WebContents` native views (`NSView`) inside client windows.
- **Navigation & History**: Full forward/back/reload controls with status code reporting.
- **Isolated-World JavaScript**: Script execution in isolated script contexts with JSON results.
- **Popup Adoption**: Preserves opener relationships and forwards child `WebContents` to the client.
- **Process Diagnostics**: Renderer termination observation with exit codes.

---

## Lifecycle & Threading Invariants

- **Main Thread Execution**: All SDK API calls, client callbacks, and facade operations must execute on the browser UI / AppKit main thread.
- **Event Dispatch**: Events are queued asynchronously to the message loop. Handles are monotonically increasing 64-bit integers and are never recycled.
- **Callback Epochs**: Changing the registered event callback invalidates previously queued events through an epoch counter, preventing dangling callbacks.
- **Teardown Sequence**: The client must detach tabs (`tab_attach(tab, NULL)`) before destroying parent views. Profiles can only be closed once all child tabs have been closed.

---

## Chromium Build Integration

To embed this SDK into a Chromium source tree:

1. Copy or link `sdk/` to `src/riarc/sdk/` within the Chromium checkout.
2. In Chromium's `src/chrome/browser/BUILD.gn`, add the SDK sources to the `//chrome/browser:core` target:

```gn
sources += [
  "//riarc/sdk/chromium/ri_sdk.mm",
  "//riarc/sdk/chromium/ri_chrome_main_extra_parts.mm",
  "//riarc/sdk/chromium/ri_application_events.mm",
]
```

3. In `chrome/browser/chrome_browser_main_mac.mm`, register the extra parts during `PreEarlyInitialization`:

```objc
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"

void ChromeBrowserMainPartsMac::PreEarlyInitialization() {
  ChromeBrowserMainPartsPosix::PreEarlyInitialization();
  AddParts(riarc::CreateBrowserMainExtraParts());
}
```
