# RiArc Chromium SDK

The RiArc Chromium SDK compiles inside Chromium `159.0.8154.113` and exposes a versioned C ABI (`sdk/include/riarc.h`) to an independently built native Swift and AppKit client without CEF, WKWebView, or Electron.

ABI v2 (`RI_API_VERSION_2`) is the single supported function table. Requests for unsupported versions return `NULL`. Native clients never include Chromium C++ headers or link Chromium internal symbols.

## Architecture and Startup Flow

`sdk/chromium/ri_chrome_main_extra_parts.mm` integrates into Chromium's browser-process startup pipeline:

1. `PreEarlyInitialization`: Activates SDK host mode when the embedding executable registered a `ri_engine_config` via `ri_engine_run` or when `--riarc-client=/path/to/client.dylib` is supplied in non-release builds. Release bundles (flagged with `RiarcReleaseBuild` in `Info.plist` or signed with Hardened Runtime / Library Validation) ignore `--riarc-client`. Active SDK mode appends `--no-startup-window`, `--no-first-run`, and `--no-default-browser-check`.
2. `PreBrowserStart`: Starts application window diagnostics and installs a `ScopedKeepAlive(KeepAliveOrigin::APP_CONTROLLER)` so Chromium's event loop stays alive with zero Chromium browser windows open.
3. `PostBrowserStart`: Invokes `on_engine_ready` with `ri_get_api_versioned(RI_API_VERSION_2)`. When `--riarc-client` is active in non-release builds, loads the dylib with `dlopen` and invokes `riarc_client_start_v2`.
4. `PostMainMessageLoopRun`: Calls `on_engine_shutdown` (or `riarc_client_stop`), runs `ShutdownSDK()` to cancel pending requests, commit profile and local-state prefs, and release resources, then stops window diagnostics. An injected client dylib is not unloaded with `dlclose` because registered Objective-C classes persist for the process lifetime.

The shipped application uses the forward embedding path: `client/macos/App/RiArcMain.swift` owns `main()`, links `Chromium Framework`, and calls `ri_engine_run`. The `--riarc-client` dylib path lets `tests/run_sdk_contract.py` drive the same engine with a frozen client binary.

## Modular Adapter Layout

The SDK is split into focused modules under `sdk/chromium/` alongside a small Objective-C++ sample facade in `sdk/macos/RIBrowser.h` and `sdk/macos/RIBrowser.mm`. The table below summarizes the Chromium adapter files.

| File | Responsibility |
| :--- | :--- |
| `ri_engine.cc` | Engine singleton, `ri_api_v2` function table, capability reporting, event dispatch, profile open/close/delete, PSL domain check, and `ri_engine_run` |
| `ri_tab.cc` | `WebContents` lifecycle, view attach/detach, visibility, focus, navigation stack and lifecycle events, find in page, audio/muting, zoom, PiP, fullscreen, page capture, theme color, TLS security info, and Save Web Page |
| `ri_browser_host.cc` | Headless `SdkBrowserHost` registering native client windows and tab lists into Chromium's `BrowserWindowInterface`, `TabListInterface`, and `BrowserManagerService` |
| `ri_devtools.cc` | Docked and detached Chrome DevTools hosting, panel actions, and inspected-bounds synchronization |
| `ri_context_menu.cc` | Page context menu extraction (links, media, spellcheck, subframes, dynamic extension items) and action execution |
| `ri_permissions.cc` | Site permission prompts, `HostContentSettingsMap` queries/updates, site data/cache/cookie clearing, and paginated `HistoryService` queries |
| `ri_omnibar.cc` | Profile-scoped `AutocompleteController` sessions, candidate metadata, and shortcut learning |
| `ri_favicon.cc` | On-disk `FaviconService` lookup sessions without network fetches or live tabs |
| `ri_downloads.cc` | `DownloadManager` observation, pause/resume/cancel controls, and profile download preferences |
| `ri_extensions.cc`, `ri_extension_popup.cc`, `ri_extension_interception.cc` | Per-profile MV3 extension runtime, Web Store/CRX/unpacked installs, native prompt interception, headless extension popups, action menus, and `chrome.commands` |
| `ri_import.cc` | Async batch import for history, favicons, extensions, passwords, cookies, search engines, and autofill |
| `ri_auth_and_dialogs.cc` | HTTP Basic/Digest/Proxy authentication login delegates, JavaScript dialogs, and `beforeunload` dispatch |
| `ri_password_and_autofill.cc` | Native password save/update prompt routing and autofill address/card prompt interception |
| `ri_platform_mac.mm`, `ri_chrome_main_extra_parts.mm`, `ri_application_events.mm` | macOS `NSView` reparenting, `ChromeMain` startup hooks, Dock menu bridging, and application reopen/URL/command events |

Shared internal headers live in `ri_sdk_internal.h`, `ri_browser_host.h`, `ri_extensions.h`, `ri_platform.h`, `ri_chrome_main_extra_parts.h`, and `ri_application_events.h`.

## Capability Boundary (ABI v2)

All slots in `ri_api_v2` are implemented, advertising 45 active capability flags (all bits in `sdk/include/riarc.h` except `RI_CAP_COLOR_CHOOSER`, as macOS Blink renders an in-page color picker and `tab_respond_color_chooser` returns `RI_UNSUPPORTED`). See [docs/specs/sdk-abi.md](../docs/specs/sdk-abi.md) for the normative contract. Key capabilities include:

- Profiles and storage: Persistent `Riarc-<key>` profiles under `--user-data-dir`, permanent profile deletion (`profile_delete_data`), per-origin permissions, site data/cache/cookie clearing, and per-profile download preferences.
- Native content and window hosting: Direct `NSView` reparenting, headless `SdkBrowserHost` window/tab registration (`window_register`, `window_sync_tabs`), Dock menu bridging, and macOS application events.
- Navigation, security, and capture: Full navigation controls, commit/abort events, back/forward stack inspection and jumps, Peek cross-origin navigation policy interception, TLS certificate chains, theme colors, fullscreen/PiP controls, Save Web Page, and viewport/full-page/portrait page capture with GPU downscaling.
- Developer and browsing tools: Native docked/undocked Chrome DevTools hosting, page context menus (media, spellcheck, dynamic extension items), find in page, zoom, audio monitoring and muting, downloads, hang/crash recovery, and isolated-world JavaScript execution.
- Omnibar, favicon cache, and unlimited history: Profile-scoped `AutocompleteController` completions (with inline autocompletion, categories, and extension omnibox), on-disk `FaviconService` lookups, and paginated `HistoryService` queries backed by unlimited history retention.
- MV3 extensions and browser import: Per-profile MV3 extension lifecycle, native install/uninstall/blocked/friction/reload prompts, headless extension popups, action context menus, `chrome.commands` shortcuts, and async batch import for history, favicons, extensions, passwords, cookies, search engines, and autofill.
- Web platform dialogs: HTTP Basic/Digest/Proxy authentication challenges, JavaScript `alert`/`confirm`/`prompt`/`beforeunload` dialogs, password save/update prompts, and autofill address/card prompts.

## Lifecycle and Threading Invariants

- Main thread execution: All SDK API calls and client callbacks execute on the browser UI and AppKit main thread. Background-thread calls return `RI_WRONG_THREAD`.
- Event dispatch: Events queue asynchronously to the main message loop. Handles are monotonically increasing 64-bit integers and are never recycled.
- Callback epochs: Replacing the event callback increments an epoch counter and invalidates previously queued events and pending interactive requests.
- Teardown sequence: Clients detach tabs (`tab_detach`) before destroying parent views. Profiles can be closed only after all child tabs and registered windows are closed.

## Chromium Build Integration

The SDK adapter calls Chromium internals that exist only inside the Chromium build image, so Chromium's GN and Ninja pipeline compiles it directly.

Two inputs are applied to the pinned Chromium `159.0.8154.113` source tree by `scripts/apply-patches.sh`:

1. The source overlay: `sdk/` is copied to `src/riarc/sdk/` via `scripts/apply-sdk-overlay.sh` and replaced wholesale on every build.
2. The 14 reviewed patches in `patches/chromium/159.0.8154.113/`: they add the 18 modular adapter sources to `//chrome/browser:core` and wire startup, headless guards, history, navigation throttle, extensions, auth, and password/autofill hooks. See [patches/chromium/README.md](../patches/chromium/README.md).

The adapter compiles inside `//chrome/browser:core` rather than a separate target because `//chrome/browser` is not visible to new targets and GN rejects a `browser` to `SDK` to `browser` dependency cycle.

`scripts/build-sdk.sh` builds the `chrome` target to `out/Riarc/Chromium.app` and runs `scripts/package-app.sh` to package `build/Riarc.app` with RiArc's executable, bundle identifiers, display names, entitlements, and signatures. `scripts/build-client.sh` compiles the Swift client into `build/RiArc` and `build/libRiarc.dylib`.
