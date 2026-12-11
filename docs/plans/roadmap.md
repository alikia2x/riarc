# RiArc Product and Engineering Roadmap

- DocType: plan
- Status: Planned
- Reviewed: false
- Updated: 2026-12-12

*Updated 2026-12-12.* RiArc aims to reproduce the complete core feature set, workspace workflow, and visual polish of Arc for macOS behind a unified C ABI engine boundary (`sdk/include/riarc.h`).

## Current State

RiArc has completed Milestones 1, 2, and 3 on top of the native macOS host shell and the Chromium 155 SDK (`ri_api_v2`):

- The Swift executable owns application startup, embeds Chromium in-process on the main AppKit run loop, isolates macOS SDK builds, and keeps Chromium 155 upstream changes to six reviewed patches.
- The Chromium SDK (`sdk/chromium/ri_sdk.cc`) preserves `sdk/include/riarc.h` (`ri_api_v2`) unchanged and advertises `RI_CAP_MUTING`, `RI_CAP_FIND_IN_PAGE`, `RI_CAP_DOWNLOADS`, `RI_CAP_PERMISSIONS`, `RI_CAP_DEVTOOLS`, and `RI_CAP_ZOOM` alongside Milestone 1 and 2 capabilities (`RI_AUDIO_STATE_CHANGED`, `RI_RENDERER_TERMINATED`, profile lifecycle, tab creation and closure, native view hosting, navigation, isolated-world JavaScript evaluation, favicon events and cache lookup, profile-scoped Omnibar autocomplete, context menus, and `OpenURLFromTab` new-tab link dispositions).
- Milestone 3 additions in `sdk/chromium/ri_sdk.cc` implement `tab_stop`, `RI_LOAD_PROGRESS_CHANGED`, `tab_set_muted` and `tab_is_muted`, `tab_find` and `tab_stop_find` with `RI_FIND_RESULT`, `tab_set_zoom` and `tab_get_zoom` with `RI_ZOOM_CHANGED`, media capture permissions (`RI_PERMISSION_REQUESTED` and `tab_respond_permission` backed by `HostContentSettingsMap`), `DownloadManager` and `DownloadItem` observation (`RI_DOWNLOAD_UPDATED`, `download_cancel`, `download_pause`, `download_resume`), printing via `tab_execute_edit_command` with `"Print"`, and `tab_show_devtools`, `tab_close_devtools`, and `tab_inspect_element_at`.
- The persistent workspace store (`client/macos/Store/WorkspaceStore.swift`) uses SQLite schema v4 with WAL mode enabled to store Profiles, Spaces, profile-wide Favorites, Pinned Tabs (`anchorURL` vs `currentURL`, custom titles, away-from-anchor reset, and dormant `WebContents` lifecycle with cold-startup single-active-tab instantiation), nested Folders, Today Tabs, Archived Tabs, imported Boosts, Downloads (schema v3), and per-Profile History and site permissions (schema v4).
- The multi-profile session, sidebar, and window layer (`client/macos/Session/`, `client/macos/Sidebar/`, `client/macos/Window/`) provides a borderless window, rounded content stage, docked and floating sidebar presentation, profile-scoped storage, omnibar, and favicon isolation shared across Spaces of the same Profile, Favorites grid with hover previews and corner badges, Space switcher, `SpaceTheme` gradients and grain, horizontal trackpad swipe switching, keyboard shortcuts (Ctrl+1..9, Ctrl+Left/Right, Cmd+D, Cmd+Option+N), and zero-empty-tab Command Bar flow with parent-adjacent link placement.
- Engine-first tab switching (`client/macos/Session/BrowserSessionCoordinator.swift`) calls `tab_set_visible`, `tab_attach`, `tab_focus`, and `tab_detach` before synchronous SQLite writes and SwiftUI layout refreshes, skipping redundant theme and presentation applies during same-Space tab switches.
- Native stage overlays and browsing controls (`client/macos/Stage/`, `client/macos/Sidebar/`) provide `StageFindBarView`, `StagePermissionBannerView`, an address-capsule load progress bar, clickable sidebar audio and mute indicators, page zoom controls (Cmd+=, Cmd+-, Cmd+0), printing (Cmd+P), and DevTools toggling (Opt+Cmd+I).
- The Downloads workflow (`client/macos/Sidebar/SidebarDownloadsView.swift`, `client/macos/Store/WorkspaceStore.swift`) persists downloads in SQLite schema v3, surfaces a sidebar footer Downloads stack with drag-out to Finder, and includes a Full Downloads popover with an active progress ring and pause, resume, and cancel controls.
- Site Controls, Clean URL Copy, and Browsing History (`client/macos/Sidebar/SidebarSiteControlsView.swift`, `client/macos/Session/URLCleaner.swift`, `client/macos/Sidebar/SidebarHistoryView.swift`) provide a Site Controls popover with connection status, per-origin permissions, zoom controls, Clear Site Data, and host-matched Boost toggles, strip tracking parameters via `URLCleaner` on Cmd+Shift+C, and record persistent per-Profile Browsing History in SQLite schema v4 surfaced in `SidebarHistoryView` on Cmd+Y.
- Auto-Archive policies (`client/macos/Session/TabLifecyclePolicies.swift`, `client/macos/Store/WorkspaceStore.swift`) run configurable Auto-Archive schedules while exempting Favorites, Pinned Tabs, the active tab, audible media (`RI_AUDIO_STATE_CHANGED` and `RI_CAP_AUDIO_MONITOR` in `sdk/chromium/ri_sdk.cc`), downloads, Picture-in-Picture, and unsaved drafts.
- Sidebar cleanup and Command Bar archive search (`client/macos/Sidebar/`, `client/macos/CommandBar/`) provide inline Clear and Tidy Tabs controls on the sidebar divider line, a Recent Archives popover in the sidebar footer with schedule controls and one-click restore to the original Space, folder, and position, plus a unified Command Bar merging local archive matches with Chromium omnibar results.
- Per-window Undo and Redo (`client/macos/Session/WorkspaceUndoManager.swift`) maintain a bounded window undo stack covering closed Today tabs, unloaded Pinned and Favorite tabs, folder and section moves, renames, Clear batches, Tidy Tabs groups, and deleted Spaces using Cmd+Shift+T, Cmd+Option+Z, and Cmd+Option+Shift+Z.
- Idle tab sleep and renderer recovery (`client/macos/Session/TabSleepAndRecovery.swift`, `client/macos/Stage/StageRecoveryOverlayView.swift`) automatically sleep idle background tabs using isolated-world JavaScript probes returning `scrollX`, `scrollY`, `hasPiP`, and `hasUnsavedDraft` with `window.scrollTo` restoration on wake, alongside non-blocking stage recovery cards offering Wait, Reload, and Close actions for crashed (`RI_RENDERER_TERMINATED`) and unresponsive tabs.
- Workspace importers (`client/macos/Import/`) support importing from Arc (`StorableSidebar.json`, `StorableWindows.json`, boosts, profiles, themes, folders, pinned tabs, and split views), Chrome (`Local State` and `Bookmarks`), and Safari (`Bookmarks.plist`).
- Milestone 4 and later features remain unimplemented: Split View, Peek, Shift-hover pre-warm, Little Arc, multi-window tear-off, Air Traffic Control, concentric geometry polish and AppKit scroll-view migration, unified Actions and recents Command Bar, remappable shortcuts, Chrome extensions, Media Player island, Picture-in-Picture, Smart Page Capture, Reader and Dark Mode, Shield, and Library, Notes, Easels, Passwords, and sync, along with the remaining declared `ri_api_v2` slots (`tab_resign_focus`, `tab_respond_navigation_policy`).

## Planned Direction

Work proceeds in seven milestones organized around Arc's full feature set, delivering core workspace behavior and browser parity before secondary utilities and ecosystem extensions.

### Milestone 1: Profiles, Spaces, Folders, Pinned Pages, and Tab Lifecycle

Establish the persistent workspace model defined in [Product Model Specification](../specs/product-model.md).

- Persist Profiles, Spaces, Favorites, Pinned Tabs, nested Folders, Today Tabs, and Archives in SQLite with WAL enabled.
- Isolate storage partitions (cookies, storage, cache, history, and extensions) per Profile while allowing multiple Spaces to share one Profile.
- Support Favorites as a stationary top grid across Spaces of the same Profile, including live hover previews and corner badges.
- Implement Pinned Tabs with separate `anchorURL` and `currentURL` state, away-from-anchor indicators with one-click reset, custom titles, and dormant `WebContents` lifecycle so cold startup instantiates only the active tab and closing a pinned tab frees its web process without removing its sidebar entry.
- Support nested Folders with color tints, custom icons, and collapse state without unloading live child tabs.
- Implement Space creation, themes, and instant switching via keyboard shortcuts, footer switcher, and horizontal trackpad swipe.
- Match Arc's tab placement and zero-empty-tab flow so new-tab commands open the Command Bar before creating a page and links opened from a tab stack cleanly beside their source.
- Provide importers for Arc (`StorableSidebar.json`, Profiles, Spaces, themes, folders, pinned tabs, split views, and boosts), Chrome, and Safari.

### Milestone 2: Archive, Clear, Tab Sleep, Undo, and Recovery

Implement Arc's automatic tab cleanup, retrieval, memory management, and window-level undo.

- Auto-archive inactive Today tabs on a configurable schedule while exempting Favorites, Pinned Tabs, active media or calls, downloads, Picture-in-Picture, and unsaved drafts.
- Add one-click Clear on the sidebar divider line to archive Today tabs in a batch, alongside optional Tidy Tabs automatic grouping into named Today folders.
- Add Recent Archives at the bottom of the sidebar and searchable from the Command Bar, plus reopening recently closed or archived tabs back to their original position.
- Implement a per-window undo stack covering closed tabs, folder reorganization, renames, unpins, Tidy groups, and deleted Spaces.
- Add automatic memory-saving sleep for idle background tabs with URL and scroll restoration, plus a non-blocking recovery card when a renderer hangs or crashes.

### Milestone 3: Essential Browser Parity and Switch Responsiveness

Complete the remaining daily browsing capabilities behind `sdk/include/riarc.h` and eliminate tab-switch lag.

- Implement stop loading, load progress, Find in Page, Page Zoom, tab audio indicators and click-to-mute, native permission prompts, printing, and Chrome DevTools.
- Build the Downloads workflow with a sidebar footer Downloads stack showing recent files, progress, cancel controls, and drag-out to Finder, plus a full Downloads view.
- Add Site Controls in the address bar centralizing TLS certificate info, site permissions, zoom, site data clearing, installed extensions, and boosts, along with clean URL copy and History.
- Signal engine visibility and focus immediately upon tab selection ahead of AppKit and SwiftUI layout passes, applying the latency optimization measured in Yab.

### Milestone 4: Split View, Peek, Little Arc, Multi-Window, and Routing

Deliver Arc's multi-pane layouts, preview cards, and cross-Space link routing.

- Support Split View inside the content stage with combined sidebar rows, per-pane navigation bars, draggable split dividers, sidebar drag-to-split, and per-pane link placement.
- Implement Peek modal previews over the dimmed parent page for cross-origin links from Favorites and Pinned Tabs, Shift-clicked links, and Command Bar previews, with one-click promotion into Today tabs without reloading.
- Add Shift-hover link previews to highlight and pre-warm links before clicking into Peek.
- Implement Little Arc floating windows for external app links and quick lookups, with dismissal back to the calling app or live promotion into a Space without reloading.
- Support multiple browser windows and dragging tabs across windows or off the window edge to tear off into a new window.
- Add Air Traffic Control URL rules to route external links and new tabs into designated Spaces and Profiles.

### Milestone 5: Arc UI Polish, Motion, and Unified Command Bar

Align window chrome, animations, and keyboard-first navigation with Arc's interface feel.

- Apply Arc's concentric rounded geometry, resizable sidebar with narrow-width control folding, Space color gradients and tactile grain textures, and zero-reflow floating sidebar reveal in compact mode.
- Migrate the sidebar tab list and Space pager to AppKit scroll views with cell reuse and smooth spring transitions as Space sizes grow.
- Expand the Command Bar to merge open tabs, dormant pinned tabs, Spaces, bookmarks, and an Actions mode for registered browser commands ahead of Chromium autocomplete, alongside a recent-tab thumbnail switcher.
- Support user-remappable keyboard shortcuts with conflict checks and site-shortcut passthrough warnings.

### Milestone 6: Extensions, Media Player, Capture, Dark Pages, and Boosts

Expose Chrome extensions, media controls, and page customization through the SDK boundary.

- Enable Chrome Web Store and unpacked MV3 extensions per Profile, surfacing extension buttons, badges, popups, and shortcuts in Site Controls and an optional compact strip.
- Add a translucent Media Player island in the sidebar footer for background playback across Spaces, plus automatic and manual floating Picture-in-Picture windows for video and calls.
- Add Smart Page Capture (Portrait Mode) with element snapping, region selection, and full-page capture onto a Space backdrop, alongside Reader Mode and built-in Dark Pages applied before first paint.
- Add per-site CSS and JavaScript Boosts (compatible with Arc's Boost format), engine-level ad and tracker filtering (Shield) with persistent element hiding, and userscript support.

### Milestone 7: Library, Notes and Easels, Passwords, and Ecosystem

Complete Arc's secondary surfaces and optional cross-device and engine capabilities.

- Build the Library drawer unifying Archives, Downloads, captured media, History, Boosts, and Spaces overview.
- Add lightweight native Notes and visual canvas Easels for collecting web clippings and annotations.
- Integrate password autofill with macOS Passwords, 1Password, and Bitwarden, and add optional client-side end-to-end encrypted sync for Spaces, Favorites, Pinned Tabs, and Folders.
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
