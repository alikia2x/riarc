# RiArc Product and Engineering Roadmap

- DocType: plan
- Status: Planned
- Reviewed: false
- Updated: 2026-11-26

*Updated 2026-11-26.* RiArc is a native macOS browser built in Swift, AppKit, and SwiftUI behind a unified C ABI engine boundary (`sdk/include/riarc.h`). Its baseline goal is reproducing the complete core feature set, interaction rules, and visual polish of Arc for macOS while incorporating measured performance and engineering refinements from Yab.

## Current State

The repository has established the native macOS shell and the initial Chromium SDK implementation under `ri_api_v2`:

- Swift owns `main()`, embeds `Chromium Framework` in-process through `CFRunLoop` fusion, maintains hermetic macOS SDK builds (`scripts/ensure-hermetic-sdk.sh`), and limits upstream Chromium 155 patches to 6 reviewed diffs (`patches/chromium/155.0.8059.84/`).
- The implemented C ABI covers profile lifecycle, tab creation and closure, native view attachment and visibility, basic navigation, isolated-world JavaScript evaluation, live favicon events, profile favicon cache lookup, profile-scoped Omnibar autocomplete, and native page context menus.
- The macOS client provides a borderless window (`ArcWindow`), rounded content stage (`ContentStageView`), docked and floating sidebar presentation (`SidebarContainerView` with SwiftUI `SidebarView`), glass command bar (`CommandBarView`), application menu command routing (`MainMenuController`), and `FaviconStore`.
- Repository verification passes `make lint` (formatting, English-only compliance, header boundary checks, Python unit tests, and Swift layout tests) and `make smoke`.
- Many `ri_api_v2` entries declared in `sdk/include/riarc.h` remain unimplemented (`tab_stop`, `tab_resign_focus`, `tab_set_muted`, `tab_respond_navigation_policy`, `tab_find`, `tab_respond_permission`, `download_*`, `tab_set_zoom`, `tab_show_devtools`), and the client currently holds a single in-memory `default` profile and flat tab list without SQLite persistence, Spaces, pinned tabs, folders, Archive, Split View, Peek, Little Arc, or extensions.

## Planned Direction

Milestones follow Arc's full product surface in seven sequential stages, prioritizing core workspace semantics and essential browser parity before secondary utilities and ecosystem extensions.

### Milestone 1: Profiles, Spaces, Folders, Pinned Pages, and Tab Lifecycle

Establish the persistent four-tier workspace model defined in [Product Model Specification](../specs/product-model.md) and Arc's exact tab rules.

- Persist Profiles, Spaces, Favorites, Pinned Tabs, nested Folders, Today Tabs, and Archives in SQLite with WAL enabled.
- Separate Profile storage partitions (cookies, local storage, cache, history, extensions, and profile-scoped Favorites) from Spaces so multiple Spaces can share one Profile or isolate work and personal sessions.
- Support Favorites as a stationary top grid across Spaces within the same Profile, with live hover previews and unread or status badges on icon corners.
- Implement Pinned Tabs above the divider line with `anchorURL` and `currentURL` separation, a slash indicator between favicon and title when navigated away from the anchor, a hover square button on the favicon to return to `anchorURL`, custom user titles, and a context action to replace `anchorURL`.
- Decouple sidebar items from live `WebContents`: cold launch restores the entire sidebar tree while instantiating only the active tab, and pressing `Cmd + W` on a Pinned Tab or Favorite destroys its `WebContents` and returns it to dormant state without deleting the sidebar item.
- Support nested Folders up to 5 levels deep among Pinned Tabs, 8 folder color tints, custom icons or emoji, and collapse state without unloading live child tabs.
- Implement Space creation, naming, emoji or icon selection, color and gradient themes, and instant Space switching (`Opt + Cmd + Left/Right` with wraparound, `Ctrl + 1..9`, footer icon bar, horizontal two-finger trackpad swipe at half finger speed with end rubber-banding, and horizontal mouse wheel) driven by AppKit and Core Animation paging.
- Match Arc's tab placement and zero-empty-tab rules: `Cmd + T` and `Cmd + N` open the Command Bar before creating a page, links opened from a Today tab stack immediately after the source tab in order, links opened from Pinned Tabs or Favorites stack at the top of Today tabs, and `Cmd + D` duplicates after the source tab.
- Provide importers for Arc (`StorableSidebar.json`, Profiles, Spaces, colors, grain, folders, pinned tabs, custom names, Split pairs, and Boosts), Chrome, and Safari.

### Milestone 2: Archive, Clear, Tab Sleep, Undo, and Recovery

Implement Arc's automatic tab cleanup, retrieval, memory management, and window-level undo.

- Auto-archive untouched Today tabs after a configurable threshold (`12 hours` default, `24 hours`, `7 days`, `30 days`) on app activation or wake, exempting Favorites, Pinned Tabs, the active tab, and tabs with active audio, calls, downloads, Picture-in-Picture, or unsaved drafts, with a corner Undo toast.
- Add the `Clear` button on the sidebar divider line to archive all Today tabs in one action with animated row collapse, plus optional `Tidy Tabs` grouping of loose Today tabs into named Today folders (`Cmd + Z` undoable).
- Build **Recent Archives** at the bottom of the sidebar and searchable from the Command Bar, plus `Cmd + Shift + T` to reopen recently closed or archived tabs at their original sidebar position.
- Implement a per-window `Cmd + Z` undo stack covering closed tabs, folder moves, renames, unpins, Tidy groups, and recently deleted Spaces.
- Add automatic sleep/discard for idle background tabs (restoring URL and scroll depth on wake while exempting active audio, calls, drafts, and designated always-awake sites) and a non-blocking Wait/Reload recovery card when a renderer hangs or terminates (`RI_RENDERER_TERMINATED`).

### Milestone 3: Essential Browser Parity and Early Switch Visibility

Complete the remaining daily browsing capabilities declared in `sdk/include/riarc.h` and minimize tab-switch latency.

- Implement the unimplemented `ri_api_v2` operations and events: `tab_stop`, `RI_LOAD_PROGRESS_CHANGED`, Find in Page (`Cmd + F` with match counts), Page Zoom (`Cmd + +`, `Cmd + -`, `Cmd + 0`), tab audio activity and click-to-mute (`RI_AUDIO_STATE_CHANGED`, `tab_set_muted`), native permission prompts (camera, microphone, geolocation, notifications), printing, and Chrome DevTools (`Opt + Cmd + I`).
- Build the Downloads subsystem (`download_*` and `RI_DOWNLOAD_UPDATED`), including a sidebar footer Downloads button with a hover stack of recent files (Quick Look thumbnails, progress underline, cancel, and drag-out to Finder or other apps) and a full Downloads list (`Cmd + Shift + J`).
- Add **Site Controls** (`Cmd + E` or trailing sliders icon) centralizing TLS connection details, site permissions, zoom, clear site data, installed extensions, and Boost toggles, plus clean URL copy (`Shift + Cmd + C`) with toast feedback and History (`Cmd + Y`).
- Trigger `tab_attach`, `tab_set_visible`, and `tab_focus` immediately on tab selection before SwiftUI and AppKit layout passes commit, eliminating switch lag as measured in Yab.

### Milestone 4: Split View, Peek, Little Arc, Multi-Window, and Routing

Deliver Arc's multi-pane layouts, lightweight preview surfaces, and cross-Space link routing.

- **Split View**: Host up to 4 panes (starting with 2-pane horizontal and vertical splits) inside `ContentStageView`, represented by a combined sidebar row with pane chips, per-pane navigation bars, an active-pane outline ring, draggable split dividers that defer expensive web relayout until drag completion, sidebar drag-to-split, and Arc-exact link placement from left versus right panes.
- **Peek**: Intercept cross-origin links from Favorites and Pinned Tabs (excluding OAuth/SSO flows), `Shift`-clicks on any link, and `Opt + Return` in the Command Bar via `RI_NAVIGATION_POLICY_REQUESTED` to open a centered modal card over the dimmed parent page with no sidebar entry. Dismiss with `Esc`, `Cmd + W`, backdrop click, or pinch-in, or promote the live `WebContents` into Today tabs (`Cmd + O`, button, or pinch-out) without reloading.
- **Link Previews**: Highlight links on `Shift` hover, pre-warm the target page, and display a lightweight preview card before clicking into Peek.
- **Little Arc**: Open external app links and global `Opt + Cmd + N` requests in a minimal floating browser window scoped to the matched Space and Profile, supporting `Cmd + W` dismissal back to the calling app and live promotion (`Cmd + O`, `Ctrl + Cmd + F`, or green window button) into the main window without reloading.
- **Multi-Window and Tab Tear-Off**: Support multiple independent browser windows, dragging tabs across windows or past the window edge to detach into a new window without reloading.
- **Air Traffic Control**: Route incoming external links and new tabs automatically into designated Spaces and Profiles using longest-match host, path, and wildcard rules.

### Milestone 5: Arc UI Details, Motion, and Unified Command Bar

Refine geometry, textures, animations, and keyboard-first navigation to match Arc's visual and tactile feel.

- **Concentric Geometry and Space Textures**: Apply Arc's concentric corner radii (`18 pt` window outer radius, `10 pt` content stage with `8 to 10 pt` inset, `10 pt` comfortable / `8 pt` compact row radius, `15 pt` footer island), `164 to 500 pt` resizable sidebar bounds, automatic header folding into `...` below `~228 pt`, `15.5 pt` `+ New Tab` plate, `24 pt` speaker audio plate, and Space themes with gradient blend, lightness, and `grain`, `sand`, `denim`, and `tweed` textures paired with tactile sliders.
- **Compact Mode and Large-Tree Sidebar Performance**: Maintain zero-reflow floating sidebar overlay on `Cmd + S` (`4 pt` edge hover and leftward velocity reveal, sticky hover during typing, menus, and drag-and-drop, floating edge resize, `~100 ms` settle), and adopt AppKit `NSScrollView` cell reuse and `0.20 s` critically damped Space paging (`sublayerTransform`) so large tab trees switch without dropped frames.
- **Unified Command Bar and Actions Mode**: Anchor at `~35%` viewport height, display recent MRU tabs on empty `Cmd + T`, pre-select the current URL on `Cmd + L`, enter **Actions Mode** on `Tab` in the empty bar (Space-colored pill, outer glow, squeeze animation, keycap shortcuts for every registered command), merge open tabs, dormant pinned tabs, Spaces, bookmarks, and native actions ahead of Chromium `AutocompleteController` suggestions, and add the `Ctrl + Tab` MRU thumbnail card switcher.
- **Custom Shortcuts and Site Passthrough**: Allow user-remappable shortcuts in Settings with conflict checks and a toast warning when a site captures `Cmd + S`, `Cmd + [`, or `Cmd + ]`.

### Milestone 6: Extensions, Media Player, Capture, Dark Pages, and Boosts

Extend the C ABI and native UI to support Chrome extensions, media controls, and page customization.

- **Chrome Extensions**: Enable Chromium's native extension runtime per Profile, supporting Chrome Web Store (`.crx`) and unpacked MV3 extensions, toolbar action buttons, badges, extension popups, and extension keyboard shortcuts surfaced in Site Controls (`Cmd + E`) and an optional compact strip.
- **Media Player Island and Picture-in-Picture**: Render a concentric translucent mini-player in the sidebar footer whenever audio or video plays in background tabs across any Space (artwork, scrub bar, 15-second skip, multi-player switcher, click to jump to tab), and automatically float active video or call streams into an always-on-top Picture-in-Picture window on tab leave (`Cmd + Shift + P`).
- **Smart Capture (Portrait Mode), Reader Mode, and Dark Pages**: Add `Shift + Cmd + 2` capture with DOM-element snapping, region drag, viewport, and full-page shots framed on Space backdrop with sensitive-field redaction. Add `Opt + Cmd + R` Reader Mode preserving live page state, and add `Opt + Shift + D` built-in Dark Pages applied before first paint for sites without native dark styling.
- **Boosts, Content Blocking, and Userscripts**: Add per-site CSS/JS Boosts (compatible with Arc's `boosts/` format) with live color, font, and element-zap editing, engine-level ad and tracker filtering (Shield) with persistent cosmetic hiding (`Shift + Cmd + H`), and `.user.js` support.

### Milestone 7: Library, Notes and Easels, Passwords, and Ecosystem

Complete Arc's secondary surfaces and optional cross-device and engine extensions.

- **Library Drawer**: Unified sidebar-accessible browser drawer for Archives, Downloads and captured media, History, Boosts, and Spaces overview.
- **Notes and Easels**: Lightweight native scratchpad Notes and visual canvas Easels for pinning live web clippings and annotations.
- **Passwords and Encrypted Sync**: Integrate Chromium password autofill cleanly with macOS Passwords, 1Password, and Bitwarden, and add optional client-side end-to-end encrypted sync for Spaces, Favorites, Pinned Tabs, and Folders across Macs.
- **Engine SDK Expansion and Optional Automation**: Evaluate adding secondary engine adapters behind `sdk/include/riarc.h` (such as WebKit for Apple Pay or FairPlay DRM) or an out-of-process SDK transport if stability or platform capabilities justify it, plus an optional local automation socket for isolated agent tabs with explicit human confirmation on irreversible actions.

## Explicit Non-Goals

- No built-in email client (unlike Yab's `MailCore`).
- No mandatory cloud account or proprietary AI subscription required for core browsing.

## Open Decisions

- Choose the tab-count threshold for migrating `SidebarContainerView` from a single SwiftUI list inside `NSHostingView` to an AppKit `NSScrollView` with reusable per-row cells.
- Choose whether installed extension buttons appear primarily inside Site Controls (`Cmd + E`) or in a collapsible header strip.
- Decide how Shield filter matching integrates into the Chromium SDK adapter (driving Chromium `declarativeNetRequest` directly versus a custom C++ URL filter matcher).
- Confirm priority ordering in Milestone 7 between Notes/Easels and encrypted cross-device sync.

## Related Resources

- [0001: Unified Engine SDK Boundary](../decisions/0001-engine-sdk-boundary.md)
- [Product Model Specification](../specs/product-model.md)
- [SDK ABI Specification](../specs/sdk-abi.md)
- [Arc Reverse Engineering](../research/arc-analysis.md)
- [Yab Architecture and Feature Analysis](../research/yab-analysis.md)
