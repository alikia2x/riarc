# RiArc Product and Engineering Roadmap

- DocType: plan
- Status: Planned
- Reviewed: false
- Updated: 2026-12-29

RiArc reproduces the core feature set, workspace workflow, and visual polish of Arc for macOS behind a unified C ABI engine boundary (`sdk/include/riarc.h`).

## Current State

RiArc runs on the native macOS Swift and AppKit host shell embedded with Chromium `159.0.8154.113` behind the `ri_api_v2` C ABI (`sdk/include/riarc.h`). The codebase has completed Milestones 1, 2, and 3 alongside major subsystems from Milestones 4 through 7:

- Engine hosting and patches: The Swift executable (`client/macos/App/RiArcMain.swift`) owns application startup, embeds Chromium `159.0.8154.113` in-process on the main AppKit run loop, isolates macOS SDK builds, and limits upstream Chromium edits to 14 reviewed patches in [patches/chromium/README.md](../../patches/chromium/README.md).
- Modular Chromium SDK: The adapter under `sdk/chromium/` splits engine integration into focused modules (`ri_engine.cc`, `ri_tab.cc`, `ri_browser_host.cc`, `ri_devtools.cc`, `ri_context_menu.cc`, `ri_permissions.cc`, `ri_omnibar.cc`, `ri_favicon.cc`, `ri_downloads.cc`, `ri_extensions.cc`, `ri_extension_popup.cc`, `ri_extension_interception.cc`, `ri_import.cc`, `ri_auth_and_dialogs.cc`, `ri_password_and_autofill.cc`, `ri_platform_mac.mm`, `ri_chrome_main_extra_parts.mm`, and `ri_application_events.mm`). Every function pointer in `ri_api_v2` is populated, and `get_info` advertises 45 active capability flags (all flags defined in `sdk/include/riarc.h` except `RI_CAP_COLOR_CHOOSER`, since Chromium on macOS renders an in-page color picker).
- SQLite schema v11 workspace store: `client/macos/Store/WorkspaceStore.swift` and `WorkspaceStore+Migrations.swift` persist Profiles, Spaces, profile-wide Favorites, Pinned Tabs (`anchorURL` vs `currentURL`, custom titles, away-from-anchor reset, and dormant `WebContents` lifecycle with cold-startup single-active-tab instantiation), nested Folders, Today Tabs, Archived Tabs, Downloads (with `source_url`), Split Groups (with orientation and pane ratios), per-item mute state (`is_muted`), and Browser Import deduplication provenance (`import_provenance`) in WAL mode. Browsing history and site permissions are backed directly by Chromium profile services rather than duplicated in SQLite.
- Multi-profile session, sidebar, and window chrome: `client/macos/Session/`, `client/macos/Sidebar/`, and `client/macos/Window/` provide a borderless window with monochrome resting traffic lights and Tahoe spacing, a `6pt` rounded content stage retaining a subtle empty-stage shadow, docked and `5pt`-inset floating sidebar presentation with unified `CADisplayLink` docking and Library transitions, profile-scoped storage, omnibar, and favicon isolation shared across Spaces of the same Profile, Favorites grid (max 3 columns) with unread/count badges, hover tooltips, and double-click anchor reset, leading tab audio controls and nested pill indentation, inline rename without Cancel/Save popovers, Space switcher with single-layer custom Space glyphs and harmonized theme tinting, `SpaceTheme` gradients and 4 selectable noise textures (`grain`, `sand`, `denim`, `tweed`), curated 8x7 monochrome Icon Picker, horizontal trackpad swipe switching with cached adjacent Space snapshots, `Warn Before Quitting` app-menu toggle and confirmation modals (Quit, Clear Archives, Clear History, Delete Profile), separate spatial tab cycling (`Cmd+Opt+Up/Down`) and MRU Tab Switcher (`Ctrl+Tab`/`Ctrl+Shift+Tab`), per-profile Settings overrides with profile delete protection, and a `660pt` Command Bar flow with `Tab`-to-Search Site Search pills, `Cmd+Return`/`Opt+Return` submission dispositions, expanded built-in Actions, and parent-adjacent link placement.
- Engine-first switching, browsing parity, and native DevTools: `client/macos/Session/BrowserSessionCoordinator.swift` signals visibility, attachment, and focus to the engine ahead of synchronous SQLite writes and SwiftUI refreshes. Native stage and sidebar controls provide Find in Page, permission banners, TLS security inspection (`CertificatePanelPresenter`), back/forward stack previews, address-capsule load progress, audio and mute indicators, page zoom, printing, Clean URL Copy (`URLCleaner` with tracker-stripped toast copy), Downloads stack and popover, and docked or detached DevTools hosting (`DevToolsWindowController` and `DeveloperModeTopBarView` with native `NSMenu` split options).
- Archive, sleep, undo, and recovery: `TabLifecyclePolicies.swift`, `WorkspaceUndoManager.swift`, and `TabSleepAndRecovery.swift` implement configurable Auto-Archive with media, download, PiP, and draft exemptions, inline Clear and Tidy Tabs controls, Recent Archives restoration, bounded per-window Undo and Redo, automatic idle tab sleep with scroll restoration, and non-blocking recovery overlays for hung (`RI_RENDERER_UNRESPONSIVE`) and crashed (`RI_RENDERER_TERMINATED`) renderers.
- Split View and Peek: `StagePaneView.swift`, `StageSplitDropOverlayView.swift`, `StagePeekCardView.swift`, and `BrowserSessionCoordinator+SplitAndPeek.swift` implement horizontal and vertical multi-pane Split View (`220pt` horizontal pane floor, divider double-click equalize, focused-pane persistent controls, and crisp `2pt` drop outline) with combined sidebar rows and drag-to-split, alongside frameless modal Peek cards backed by `RI_NAVIGATION_POLICY_REQUESTED` with a floating vertical action rail, swipe-right dismiss, and `Cmd+O` or one-click promotion into Today tabs or Split View.
- Little Arc and Air Traffic Control: `client/macos/LittleArc/` provides floating Little Arc windows with searchable Space promotion (`Move to Today` / `Move to Pinned`), a bottom Downloads tray, and live promotion into a Space without reloading. `client/macos/Settings/AirTrafficControlModels.swift` implements URL routing rules that send external links into target Spaces or Little Arc.
- Tab Switcher HUD: `client/macos/TabSwitcher/TabSwitcherHUDView.swift` and `TabMRUHistory.swift` provide an animated MRU thumbnail switcher (`Ctrl+Tab`, `Ctrl+W` live close) backed by GPU-downscaled viewport captures (`RI_CAP_CAPTURE_RESIZE`), honoring Reduce Motion.
- Chrome MV3 Extensions: `client/macos/Extensions/` and `sdk/chromium/ri_extensions.cc`, `ri_extension_popup.cc`, `ri_extension_interception.cc`, and `ri_browser_host.cc` support per-profile unpacked, CRX, and Chrome Web Store MV3 extensions with native install/uninstall/blocked/friction/reload prompts, borderless animated extension popups, action context menus, toolbar and Site Controls pinning and reordering, `chrome.commands` keyboard shortcuts, and extension omnibox integration.
- Page Capture: `StageCaptureOverlayView.swift` and `tab_capture_page` implement permission-free viewport/region selection, full-page capture, and portrait capture.
- Library and Unlimited History: `SidebarLibraryView.swift`, `SidebarHistoryView.swift`, `SidebarLibraryMediaSupport.swift`, and `StageFullHistoryView.swift` unify Media (scanning Desktop, Documents, and Downloads with Quick Look and Copy), Downloads (missing-file detection and retry), Spaces card switcher, Archived Tabs, and paginated Chromium history (`By Date` and `By Site`) in the Library rail, backed by unlimited history retention (`0013-unlimited-history-retention.patch`, `RI_CAP_UNLIMITED_HISTORY`).
- Multi-browser Import: `client/macos/Import/` and `sdk/chromium/ri_import.cc` import Spaces, bookmarks, history, favicons, extensions, passwords, cookies, search engines, and autofill data from Arc, Chrome, Safari, Firefox, and HTML bookmarks with deduplication via `import_provenance`.
- Web Platform Wave 2A and 2B: `ri_auth_and_dialogs.cc`, `ri_password_and_autofill.cc`, `WebPlatformModalViews.swift`, and `StageCredentialPopoverView.swift` provide native HTTP Basic/Digest/Proxy authentication prompts, JavaScript dialogs (`alert`, `confirm`, `prompt`, `beforeunload`), HTML5 fullscreen and Picture-in-Picture controls, Save Web Page (HTML, Complete HTML, MHTML), per-profile download preferences, password save and update prompts, and autofill address and payment card prompts.
- Mini Player: `SidebarMiniPlayerView.swift` provides a sidebar footer media control island for background audio and video playback across Spaces (excluding currently active and visible split-pane tabs, with non-destructive Close Mini Player pause/mute dismissal), track controls, mute, and Picture-in-Picture.
- Software Updates: `client/macos/Updates/` (`AppUpdaterController`, `AppcastParser`, `UpdateSignatureVerifier`) and `scripts/generate-appcast.py` implement opt-in Sparkle-compatible appcast checking, Ed25519 signature verification, and staged relaunch updates configured via `scripts/package-app.sh`.
- Remaining unimplemented work: Shift-hover pre-warm, multi-window tab tear-off and cross-window drag, AppKit scroll-view sidebar migration, unified Command Bar Actions mode, user-remappable keyboard shortcuts, per-site CSS/JS Boosts runtime injection, Reader Mode, built-in Dark Pages, Shield ad and tracker filtering, Notes and Easels, third-party password manager autofill integration, encrypted cross-device sync, and secondary engine adapters.

## Planned Direction

Work proceeds in seven milestones organized around Arc's full feature set, delivering core workspace behavior and browser parity before secondary utilities and ecosystem extensions.

### Milestone 1: Profiles, Spaces, Folders, Pinned Pages, and Tab Lifecycle

Completed. Establishes the persistent workspace model defined in [Product Model Specification](../specs/product-model.md).

- Persist Profiles, Spaces, Favorites, Pinned Tabs, nested Folders, Today Tabs, and Archives in SQLite with WAL enabled.
- Isolate storage partitions (cookies, storage, cache, history, and extensions) per Profile while allowing multiple Spaces to share one Profile.
- Support Favorites as a stationary top grid across Spaces of the same Profile, including live hover previews and corner badges.
- Implement Pinned Tabs with separate `anchorURL` and `currentURL` state, away-from-anchor indicators with one-click reset, custom titles, and dormant `WebContents` lifecycle so cold startup instantiates only the active tab and closing a pinned tab frees its web process without removing its sidebar entry.
- Support nested Folders with color tints, custom icons, and collapse state without unloading live child tabs.
- Implement Space creation, themes, and instant switching via keyboard shortcuts, footer switcher, and horizontal trackpad swipe.
- Match Arc's tab placement and zero-empty-tab flow so new-tab commands open the Command Bar before creating a page and links opened from a tab stack cleanly beside their source.
- Provide importers for Arc, Chrome, Safari, Firefox, and HTML bookmarks.

### Milestone 2: Archive, Clear, Tab Sleep, Undo, and Recovery

Completed. Implements Arc's automatic tab cleanup, retrieval, memory management, and window-level undo.

- Auto-archive inactive Today tabs on a configurable schedule while exempting Favorites, Pinned Tabs, active media or calls, downloads, Picture-in-Picture, and unsaved drafts.
- Add one-click Clear on the sidebar divider line to archive Today tabs in a batch, alongside optional Tidy Tabs automatic grouping into named Today folders.
- Add Recent Archives at the bottom of the sidebar and searchable from the Command Bar, plus reopening recently closed or archived tabs back to their original position.
- Implement a per-window undo stack covering closed tabs, folder reorganization, renames, unpins, Tidy groups, and deleted Spaces.
- Add automatic memory-saving sleep for idle background tabs with URL and scroll restoration, plus a non-blocking recovery card when a renderer hangs or crashes.

### Milestone 3: Essential Browser Parity and Switch Responsiveness

Completed. Completes daily browsing capabilities behind `sdk/include/riarc.h` and removes tab-switch lag.

- Implement stop loading, load progress, Find in Page, Page Zoom, tab audio indicators and click-to-mute, native permission prompts, printing, and docked or detached Chrome DevTools.
- Build the Downloads workflow with a sidebar footer Downloads stack showing recent files, progress, cancel controls, and drag-out to Finder, plus a full Downloads view.
- Add Site Controls in the address bar centralizing TLS certificate info, site permissions, zoom, site data clearing, and installed extensions, along with clean URL copy and unlimited History.
- Signal engine visibility and focus immediately upon tab selection ahead of AppKit and SwiftUI layout passes, applying the latency optimization measured in Yab.
- Support core web platform dialogs and prompts (HTTP authentication, JavaScript dialogs, `beforeunload`, Save Web Page, download preferences, password prompts, and autofill prompts).

### Milestone 4: Split View, Peek, Little Arc, Multi-Window, and Routing

Core features completed (Split View, Peek, Little Arc, and Air Traffic Control). Shift-hover pre-warm and multi-window tab tear-off remain open.

- Support Split View inside the content stage with combined sidebar rows, per-pane navigation bars, draggable split dividers, sidebar drag-to-split, and per-pane link placement.
- Implement Peek modal previews over the dimmed parent page for cross-origin links from Favorites and Pinned Tabs, Shift-clicked links, and Command Bar previews, with one-click promotion into Today tabs without reloading.
- Add Shift-hover link previews to highlight and pre-warm links before clicking into Peek.
- Implement Little Arc floating windows for external app links and quick lookups, with dismissal back to the calling app or live promotion into a Space without reloading.
- Support multiple browser windows and dragging tabs across windows or off the window edge to tear off into a new window.
- Add Air Traffic Control URL rules to route external links and new tabs into designated Spaces and Profiles.

### Milestone 5: Arc UI Polish, Motion, and Unified Command Bar

In progress. Concentric geometry, Space themes, floating sidebar reveal, and the recent-tab thumbnail switcher are complete. AppKit scroll-view migration, unified Command Bar Actions mode, and remappable shortcuts remain open.

- Apply Arc's concentric rounded geometry, resizable sidebar with narrow-width control folding, Space color gradients and tactile grain textures, and zero-reflow floating sidebar reveal in compact mode.
- Migrate the sidebar tab list and Space pager to AppKit scroll views with cell reuse and smooth spring transitions as Space sizes grow.
- Expand the Command Bar to merge open tabs, dormant pinned tabs, Spaces, bookmarks, and an Actions mode for registered browser commands ahead of Chromium autocomplete, alongside a recent-tab thumbnail switcher.
- Support user-remappable keyboard shortcuts with conflict checks and site-shortcut passthrough warnings.

### Milestone 6: Extensions, Media Player, Capture, Dark Pages, and Boosts

In progress. MV3 extensions, the Mini Player island, Picture-in-Picture, and Smart Page Capture are complete. Reader Mode, built-in Dark Pages, Boosts, and Shield remain open.

- Enable Chrome Web Store, CRX, and unpacked MV3 extensions per Profile, surfacing extension buttons, badges, popups, and shortcuts in Site Controls and the toolbar strip.
- Add a translucent Mini Player island in the sidebar footer for background playback across Spaces, plus floating Picture-in-Picture controls for video and calls.
- Add Smart Page Capture (viewport, region, full-page, and portrait modes), alongside Reader Mode and built-in Dark Pages applied before first paint.
- Add per-site CSS and JavaScript Boosts (compatible with Arc's Boost format), engine-level ad and tracker filtering (Shield) with persistent element hiding, and userscript support.

### Milestone 7: Library, Notes and Easels, Passwords, and Ecosystem

In progress. The Library drawer, unlimited History, multi-browser Import, and opt-in Software Updates are complete. Notes and Easels, third-party password manager integration, encrypted sync, and secondary engine adapters remain open.

- Build the Library drawer unifying Archives, Downloads, captured media, History, and Spaces overview.
- Add lightweight native Notes and visual canvas Easels for collecting web clippings and annotations.
- Integrate password autofill with macOS Passwords, 1Password, and Bitwarden, and add optional client-side end-to-end encrypted sync for Spaces, Favorites, Pinned Tabs, and Folders.
- Deliver signed, opt-in software updates via Sparkle-compatible appcast feeds with Ed25519 verification.
- Evaluate adding secondary engine adapters behind `sdk/include/riarc.h` (such as WebKit for Apple Pay or FairPlay DRM) or an out-of-process SDK transport, plus an optional local automation socket for isolated agent tabs with explicit human confirmation on irreversible actions.

## Explicit Non-Goals

- No built-in email client.
- No mandatory cloud account or proprietary AI subscription required for core browsing.

## Open Decisions

- Choose the tab-count threshold for migrating the sidebar list from a single SwiftUI list to an AppKit scroll view with reusable cells.
- Choose whether extension buttons sit primarily inside Site Controls or in a collapsible header strip.
- Decide whether the Chromium SDK drives Chrome's native `declarativeNetRequest` engine directly or runs a custom C++ filter matcher for Shield.
- Confirm priority ordering in Milestone 7 between Notes and Easels versus encrypted cross-device sync.

## Related Resources

- [0001: Unified Engine SDK Boundary](../decisions/0001-engine-sdk-boundary.md)
- [Product Model Specification](../specs/product-model.md)
- [SDK ABI Specification](../specs/sdk-abi.md)
- [Arc Reverse Engineering](../research/arc-analysis.md)
- [Yab Architecture and Feature Analysis](../research/yab-analysis.md)
