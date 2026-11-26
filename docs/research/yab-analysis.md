# Yab Architecture and Feature Analysis

- DocType: explanation
- Reviewed: false
- Updated: 2026-11-26

*Analyzed 2026-11-26* from the `yetanotherbrowser/yab` repository (`README.md`, `docs/architecture.md`, `docs/page-engine.md`, `docs/chromium-architecture-options.md`, `docs/chromium-switch.md`, `docs/chromium-features.md`, `docs/column-appkit.md`, and `YabCore/README.md`).

This note records Yab's architecture, measured macOS performance findings, and feature inventory as external reference material for RiArc.

## System Architecture

Yab is a native macOS browser written in Swift (`Package.swift` targeting macOS 15.4+) alongside iPhone (`Phone/`), Android (`Android/`), and Cloudflare Worker sync (`sync-server/`) components.

Its browser core rests on four choices:

- Each tab holds an abstract `PageHandle` backed by either WebKit (`WKWebView`) or Chromium (`ChromiumPage`). Apple Silicon release builds default to Chromium (`Auto`) and route protected-video DRM sites and Apple Pay checkouts to WebKit via host rules (`EngineRules`). Intel and non-Chromium builds use WebKit only.
- Chromium tabs run inside a separate C++ and Objective-C++ helper (`YabCore`) built on CEF in Chrome style. `YabCore` creates `CefBrowserView` instances inside hidden frameless `CefWindow`s, reads Core Animation `CALayerHost` context IDs, and sends them over a Unix stream socket using newline-delimited JSON. The main Swift app hosts the remote layer and forwards AppKit input events back.
- Because CEF omits several browser APIs and window hooks, Yab maintains 159 patches under `YabCore/cef-patches/` and injects 22 page scripts (`Resources/PageScripts/`) via DevTools Protocol for isolated worlds, media observation, dark mode, and extension shims.
- Supporting per-site engine switching requires a SHA-256 cookie fingerprint ledger (`ChromiumSwitchCookieLedger`), periodic jar polling, and hidden-page script transfers (`EngineStorageCarry`) to copy `localStorage` and `IndexedDB` between WebKit and Chromium. WebKit-only capabilities such as Live Text on images, web archive export, and Apple Passwords do not carry over to Chromium tabs.

## Key Engineering Findings for RiArc

Yab's profiling docs surface concrete lessons directly applicable to RiArc's macOS client and SDK design.

### AppKit and Core Animation for Large Sidebars

Yab initially implemented its vertical tab column as one SwiftUI `NSHostingView` tree. Profiling in `docs/column-appkit.md` showed that with 30 tabs per Space, switching Spaces held the main thread for 65 to 95 ms because shared state writes invalidated the entire SwiftUI view graph. Moving the Space pager and tab list onto AppKit (`NSScrollView` with reusable `NSView` cells hosting small per-row `NSHostingView`s) and Core Animation layer transforms reduced Space-switch main-thread time to 16 to 25 ms.

RiArc should keep `SidebarContainerView` and future Space paging in AppKit and Core Animation so tab updates and Space switches do not invalidate the whole sidebar graph.

### Early Engine Visibility During Tab Switching

Yab measured tab-switch latency across process models in `docs/chromium-architecture-options.md`:

- Unix socket communication between the app and helper added only 0.2 to 0.3 ms.
- Baseline tab switches took 33 to 34 ms because SwiftUI layout and stage commit ran (~20 ms) before telling the helper to show the page (~12 ms).
- Sending the visibility command immediately at selection time, before waiting for SwiftUI layout, lowered switch latency to 10 to 12 ms, matching native Chrome.
- Hosting one hidden Chrome window per tab versus one shared Chrome window with a tab strip produced nearly identical switch latency, with the single-window spike saving ~266 MB at 60 tabs at high split/Space complexity.

In `BrowserSessionCoordinator`, RiArc should signal engine attachment, visibility, and focus as early as possible when a tab is selected rather than waiting for sidebar redraws.

### Measured Arc Interaction Details

Yab recorded Arc 1.167.0 frame by frame to reproduce several interaction rules (`docs/tab-placement.md`, `docs/new-tab.md`, `docs/space-switching.md`):

- Pressing `Cmd + T` or starting Split View opens the command field over the active page without creating an empty tab until a destination is chosen. Pressing `Cmd + N` opens a window immediately with its command field active.
- Links opened from a tab stack immediately after that source tab in order, while user-created new tabs appear at the top of Today tabs.
- Horizontal trackpad Space switching moves neighboring Space pages at half finger velocity with rubber-banding at ends and a ~0.2 s landing spring.

## Feature Inventory

The table below summarizes Yab's user-facing feature groups and their placement in RiArc's roadmap.

| Area | Features in Yab | RiArc Target |
| :--- | :--- | :--- |
| Workspace | Spaces, favorites, pinned tabs, nested folders, Today tabs, Split View, Peek, tab tear-off, window undo (`Cmd + Z`), lazy restore | Phases 1 and 2 |
| Command bar | Unified `Cmd + L` and `Cmd + T` field, local autocomplete, indexed menu commands, `Cmd + K` tab switcher, Quick Actions | Phase 3 |
| Page experience | Built-in Dark Reader (`Opt + Shift + D`), Reader Mode, Smart Capture (`Shift + Cmd + 2`), Floating PiP, footer player, PDF working copy | Phase 4 |
| Blocking and boosts | Engine-level ad blocker (Shield), persistent element hiding (`Shift + Cmd + H`), Boosts, Userscripts | Phase 5 |
| Extensions and passwords | Chrome Web Store and unpacked extensions, action badges, keychain and external password managers | Phases 5 and 6 |
| Sync and import | Arc, Chrome, and Safari importers, client-side encrypted sync (`SyncKit`) | Phases 1 and 6 |
| Non-browser extras | Integrated Gmail and IMAP client (`MailCore`), local MCP agent tabs, Raycast extension | Mail excluded, with local automation evaluated in Phase 6 |
