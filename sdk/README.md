# Riarc Chromium SDK

This module compiles inside the Chromium build image and exposes a lightweight, versioned C ABI to an independently built native AppKit client dylib. There is no CEF, WKWebView, Electron, or dependency on proprietary browser binary frameworks.

ABI v2 is the single supported function table, including profile-scoped omnibar and favicon-cache operations. Unsupported version requests return null; the loader requires `riarc_client_start_v2`.

The public interface is defined in `include/riarc.h`. The client receives a versioned function table and never links against Chromium C++ headers or libraries.

## Architecture & Startup Flow

`chromium/ri_chrome_main_extra_parts.mm` integrates into Chromium's browser-process startup pipeline:
1. PreEarlyInitialization: Checks for `--riarc-client=/path/to/client.dylib`. When active, appends `--no-startup-window`, `--no-first-run`, and `--no-default-browser-check`.
2. PreBrowserStart: Instantiates a `ScopedKeepAlive(KeepAliveOrigin::APP_CONTROLLER)` to keep Chromium's event loop running even with zero browser windows open.
3. PostBrowserStart: Dynamically loads the client library using `dlopen`, resolves `riarc_client_start_v2`, and passes `ri_get_api_versioned(RI_API_VERSION_2)`.
4. PostMainMessageLoopRun: Calls `riarc_client_stop` and shuts down SDK resources. The client dylib is deliberately not unloaded via `dlclose` because registered Objective-C classes persist for the process lifetime.

## Current Capability Boundary (ABI v2)

The v2 implementation provides:
- Isolated Chrome Profiles: Persistent profile instances mapped to subdirectories under `--user-data-dir`.
- Native Content Views: Direct hosting of Chromium `WebContents` native views (`NSView`) inside client windows.
- Navigation & History: Full forward/back/reload controls with status code reporting.
- Isolated-World JavaScript: Script execution in isolated script contexts with JSON results.
- Popup Adoption: Preserves opener relationships and forwards child `WebContents` to the client.
- Favicons: Chromium loads and caches each document icon; `RI_FAVICON_CHANGED` carries the icon URL and borrowed PNG bytes. The profile-scoped `favicon_*` functions read the existing favicon database by page URL without a network request or a live `WebContents`, so command-bar history rows and dormant sidebar items can resolve icons. The client renders decoded images from its own bounded in-memory cache.
- Process Diagnostics: Renderer termination observation with exit codes.

## Lifecycle & Threading Invariants

- Main Thread Execution: All SDK API calls, client callbacks, and facade operations must execute on the browser UI / AppKit main thread.
- Event Dispatch: Events are queued asynchronously to the message loop. Handles are monotonically increasing 64-bit integers and are never recycled.
- Callback Epochs: Changing the registered event callback invalidates previously queued events through an epoch counter, preventing dangling callbacks.
- Teardown Sequence: The client must detach tabs (`tab_detach(tab)`) before destroying parent views. Profiles can only be closed once all child tabs have been closed.

## Chromium Build Integration

This SDK is never compiled on its own. The adapter sources call Chromium
internals (`content::WebContents`, `ProfileManager`, `ContentFaviconDriver`),
which exist only inside the Chromium build image, so the adapter is compiled by
Chromium's own GN/Ninja pipeline.

Two inputs are applied to a pinned source tree by `scripts/apply-patches.sh`:

1. The source overlay: `sdk/` is copied to `src/riarc/sdk/`. The overlay owns
   that directory and is replaced wholesale on every build.
2. The reviewed patches in `patches/chromium/<version>/`: they add the adapter
   sources to `//chrome/browser:core` and register the browser main extra parts
   and the macOS application-event forwarding. See `patches/chromium/README.md`.

The adapter must compile inside `//chrome/browser:core` rather than a dedicated
target: `//chrome/browser` is not visible to new targets, and a
`browser -> SDK -> browser` cycle is rejected by GN.

The build output is not a standalone library. `scripts/build-sdk.sh` compiles
the `chrome` target to `out/Riarc/Chromium.app` and then repackages it as
`build/Riarc.app` with Riarc's executable name, bundle identifier, and display
name. Chromium Framework and its helper processes stay inside that bundle
unchanged and keep their own signatures.

The client is a separate dylib built by `scripts/build-client.sh`. It exports
`riarc_client_start_v2` and `riarc_client_stop`, and the host loads it at
`PostBrowserStart` from the `--riarc-client` switch.

## Omnibar and History

The native command bar uses the completion service in `chromium/ri_sdk.mm`. Chromium's AutocompleteController and profile-backed providers resolve input and rank candidates. Candidate acceptance preserves search POST data and navigation transitions. HistoryTabHelper records SDK-managed contents through the version-pinned eligibility patch. The public contract and current payload limits are documented in `docs/specs/sdk-abi.md`.

