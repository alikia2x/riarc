# Architecture and Subsystem Design

- DocType: explanation
- Reviewed: false
- Updated: 2026-12-25

RiArc embeds Chromium as a headless rendering and browser-services engine inside a native Swift and AppKit macOS application behind a single C ABI boundary (`sdk/include/riarc.h`).

## System Topology

Standard Chromium embeds custom UI inside `views::Widget` and `BrowserView`, requiring invasive changes across Chromium's C++ UI layer. RiArc inverts ownership so the native macOS host owns all windows and user commands:

- **Primary application ownership**: `build/Riarc.app` is the macOS application bundle. Its executable (`RiArc`, built from `client/macos/App/RiArcMain.swift`) owns `main()`, `NSApplication`, `NSWindow` hierarchies, menu bar routing, Dock presence, and macOS TCC permissions.
- **Embedded engine runtime**: Chromium Framework and its sandboxed helper processes live inside `Contents/Frameworks` and load into the client executable at launch. Chromium runs with `--no-startup-window` as a headless provider of `WebContents` views, networking, profiles, storage partitions, extensions, history, and GPU rendering.
- **RunLoop fusion**: Chromium's `BrowserCrApplication` conforms to `CrAppProtocol` and `CrAppControlProtocol`, attaching `base::MessagePumpApple` to AppKit's `CFRunLoop` (`kCFRunLoopCommonModes`).
- **Strict C ABI boundary**: All communication between the native client and the embedded Chromium engine passes through `sdk/include/riarc.h`. Native client code includes zero Chromium headers and links zero Chromium C++ symbols.

## Public C ABI Boundary (`sdk/include/riarc.h`)

The C ABI boundary decouples the Swift client from Chromium build tools and upstream C++ refactors:

1. Zero header contamination: Client code never includes Chromium headers (`base/`, `content/`, `chrome/`). `make boundary-check` enforces this invariant automatically.
2. Opaque 64-bit handles: Profiles, windows, tabs, extension popups, and query sessions use monotonically increasing `ri_handle` identifiers that are never recycled within a process lifetime.
3. Versioned function table: `ri_get_api_versioned(RI_API_VERSION_2)` returns `ri_api_v2`. Structs include `struct_size` fields and capability bits in `ri_sdk_info.capabilities` so callers can detect features cleanly.
4. Borrowed callback payloads: Event strings, byte buffers, and arrays are borrowed for the duration of the callback invocation. Clients copy any data retained past callback return.
5. Forward engine lifecycle:
   - `ri_engine_run(config)` starts Chromium from the client executable's `main()` and blocks for the lifetime of the browser.
   - `on_engine_ready` runs once browser services are available and delivers the `ri_api_v2` function table.
   - `on_engine_shutdown` runs on exit while the engine is still alive, immediately before SDK teardown.

## Chromium Engine Integration

### Lifecycle and RunLoop

- Initialization: The client invokes `ri_engine_run(&config)` from `main()`. `sdk/chromium/ri_chrome_main_extra_parts.mm` appends `--no-startup-window`, `--no-first-run`, and `--no-default-browser-check`.
- Keep-alive: `PreBrowserStart` installs a `ScopedKeepAlive` so Chromium's event loop stays active even when no Chromium browser windows exist.
- Ready callback: `on_engine_ready` runs in `ChromeBrowserMainExtraParts::PostBrowserStart`, where the client restores its SQLite workspace and opens its native windows.
- Teardown: `on_engine_shutdown` runs in `PostMainMessageLoopRun`, followed by `ShutdownSDK()`, which cancels pending requests, commits profile and local-state prefs, releases profile leases, and returns from `ri_engine_run`.

### Modular SDK Adapter (`sdk/chromium/`)

The Chromium SDK adapter compiles into `//chrome/browser:core` from modular translation units under `sdk/chromium/`. The table below summarizes each module and its ownership boundary.

| Module | Responsibility |
| :--- | :--- |
| `ri_engine.cc` | Engine singleton, `ri_api_v2` dispatch table, capability reporting, event emission, profile lifecycle and deletion, and `ri_engine_run` |
| `ri_tab.cc` | `content::WebContents` wrapper, native view attach/detach, visibility, focus, navigation lifecycle and stack, zoom, audio/muting, PiP, fullscreen, page capture, theme color, TLS security info, and Save Web Page |
| `ri_browser_host.cc` | Headless `SdkBrowserHost` mirroring client windows and tabs into Chromium's `BrowserWindowInterface`, `TabListInterface`, and `BrowserManagerService` without creating Chromium `NSWindow` instances |
| `ri_devtools.cc` | Native docked and detached Chrome DevTools hosting, panel actions, and inspected-bounds layout sync |
| `ri_context_menu.cc` | Page context menu extraction (links, media, spellcheck, subframes, dynamic extension items) and action execution |
| `ri_permissions.cc` | Site permission prompts, `HostContentSettingsMap` queries/mutations, site data clearing, and paginated `HistoryService` queries |
| `ri_omnibar.cc` | Profile-scoped `AutocompleteController` sessions, candidate ranking, and shortcut learning |
| `ri_favicon.cc` | On-disk `FaviconService` lookup sessions without network fetches or live `WebContents` |
| `ri_downloads.cc` | `DownloadManager` observation, pause/resume/cancel controls, and profile download preferences |
| `ri_extensions.cc`, `ri_extension_popup.cc`, `ri_extension_interception.cc` | Per-profile MV3 extension registry, Web Store/CRX/unpacked installs, native prompt interception, headless extension popups, action context menus, and `chrome.commands` dispatch |
| `ri_import.cc` | Async batch import into Chromium history, favicons, extensions, passwords, cookies, search engines, and autofill stores |
| `ri_auth_and_dialogs.cc` | HTTP Basic/Digest/Proxy authentication login delegates, JavaScript dialogs, and `beforeunload` dispatch |
| `ri_password_and_autofill.cc` | Native password save/update prompt routing and autofill address/card prompt interception |
| `ri_platform_mac.mm`, `ri_chrome_main_extra_parts.mm`, `ri_application_events.mm` | macOS view reparenting, `ChromeMain` startup wiring, Dock menu bridging, and application-level reopen/URL/command forwarding |

### Native macOS Client Modules (`client/macos/`)

AppKit owns windows, stage hosting, resize tracking, and modal presentation. SwiftUI renders sidebar content, overlays, and settings panels through persistent `NSHostingView` containers without directly creating or destroying Chromium tabs. The table below lists the client modules under `client/macos/`.

| Directory | Responsibility |
| :--- | :--- |
| `App/` | `RiArcMain.swift` entry point invoking `ri_engine_run` |
| `Window/` | `ArcWindow`, `ArcLayoutContainerView`, `MainMenuController`, `DevToolsWindowController`, `CertificatePanelPresenter`, `WebPlatformModalViews`, motion, and appearance |
| `Stage/` | `ContentStageView`, `StagePaneView` (Split View), `StagePeekCardView`, `StageCaptureOverlayView`, `StageFindBarView`, `StagePermissionBannerView`, `StageCredentialPopoverView`, `StageRecoveryOverlayView`, `StageFullHistoryView`, and `DeveloperModeTopBarView` |
| `Sidebar/` | `SidebarContainerView` (`NSHostingView<SidebarView>`), `SidebarViewModel`, Favorites grid, folder and tab lists, Space switcher, Downloads, Recent Archives, History, Library, Site Controls, and `SidebarMiniPlayerView` |
| `CommandBar/` | `CommandBarView`, `CommandBarContent`, and `CommandBarViewModel` backed by Chromium omnibar and local archive search |
| `Session/` | `BrowserSessionCoordinator` and extensions, `SDKBridge`, `ProfileRuntimeRegistry`, `TabRuntimeRegistry`, `FaviconStore`, `TabLifecyclePolicies`, `TabSleepAndRecovery`, `TabMRUHistory`, `WorkspaceUndoManager`, `URLCleaner`, and `DockMenuBuilder` |
| `Store/` | `WorkspaceStore` (SQLite schema v10 in WAL mode) and `WorkspaceModels` |
| `Extensions/` | `ExtensionsController`, `SDKExtensionsBridge`, `ExtensionPopupPanelController`, `ExtensionActionMenuBuilder`, `ExtensionModalViews`, `ExtensionToolbarViews`, and `StandalonePopupWindowController` |
| `Import/` | `ImportEngine`, `ImportWizardModalView`, `SDKImportBridge`, and Arc, Chrome, Safari, Firefox, and HTML bookmark importers |
| `LittleArc/` | `LittleArcWindowController` and `LittleArcWindowView` for floating external-link windows |
| `TabSwitcher/` | `TabSwitcherHUDView` for recent-tab MRU thumbnail switching |
| `Settings/` | `SettingsWindowController`, `SettingsPanesView`, `BrowserPreferences`, and `AirTrafficControlModels` |
| `Updates/` | `AppUpdaterController`, `AppcastParser`, `UpdateSignatureVerifier`, and `AppVersionInfo` for opt-in appcast updates |

### Headless Browser Host and Native Sidebar Invariants

- `SdkBrowserHost` registers native client windows with Chromium through `window_register` and `window_sync_tabs`. Chromium subsystems and MV3 extensions resolve active windows and tabs through standard interfaces while zero Chromium `NSWindow` or Views widgets are instantiated.
- `SidebarContainerView` owns one persistent `NSHostingView<SidebarView>`. Native traffic-light buttons remain in `TrafficLightHostView` above the hosting view.
- `SidebarViewModel` publishes snapshots keyed by stable item identifiers. SwiftUI view updates never instantiate, attach, detach, or destroy Chromium tabs. `BrowserSessionCoordinator` owns all engine operations.
- `FaviconStore` caches decoded `NSImage` objects and page-to-icon mappings per profile. Live tabs populate it from `RI_FAVICON_CHANGED`, while command-bar rows and dormant sidebar items resolve icons through the SDK's on-disk `favicon_*` service.

### Profiles and Storage Isolation

- Profiles map through Chromium's `ProfileManager` to `Riarc-<key>` directories under `--user-data-dir`.
- Cookies, LocalStorage, IndexedDB, cache, history, passwords, autofill profiles, and MV3 extensions are isolated per Profile.
- Multiple Spaces linked to the same Profile share one underlying Profile instance and authentication context.
- Closing a profile requires closing its tabs and registered windows first. `profile_delete_data` removes closed profile storage directories from disk.

## Threading Model and Event Dispatch

- Main thread invariant: All SDK API functions and event callbacks run on the AppKit main and Chromium UI thread. Calls from background threads return `RI_WRONG_THREAD`.
- Asynchronous event delivery: Events post to the main thread message loop and never invoke callbacks re-entrantly inside an originating API call.
- Monotonic invalidation and callback epochs: Closing a tab or replacing the event callback increments epochs and immediately drops queued events or pending interactive requests for closed handles.
- Isolated-world JavaScript: `tab_evaluate_javascript` runs in an isolated script world so web page scripts cannot tamper with client evaluation contexts.

## Upgrade Acceptance Strategy

Kernel upgrade resilience is verified directly across pinned Chromium releases (with the default pin on Chromium `159.0.8154.113`):

- When upgrading Chromium across milestones or security releases, upstream adaptations stay confined to `sdk/chromium/` and the reviewed patches in `patches/chromium/<version>/`.
- `sdk/include/riarc.h` and native client sources remain unchanged across engine upgrades.
- `scripts/verify-sdk-upgrade.sh` compiles two Chromium versions against the same frozen client binary and runs the contract test harness (`tests/run_sdk_contract.py`) on both builds.
