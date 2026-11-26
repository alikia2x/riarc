# RiArc Product and Engineering Roadmap

- DocType: plan
- Status: Planned
- Reviewed: false
- Updated: 2026-11-26

*Updated 2026-11-26.* RiArc is a native macOS browser built in Swift, AppKit, and SwiftUI behind a unified C ABI engine SDK. Its baseline goal is reproducing the complete core feature set, interaction rules, and visual polish of Arc for macOS while incorporating measured performance refinements from Yab.

## Current State

RiArc has established the native macOS application shell and the initial Chromium SDK adapter:

- The Swift executable owns the application entry point, embeds Chromium in-process on the main AppKit run loop, isolates macOS SDK builds, and keeps upstream Chromium 155 modifications to 6 reviewed patches.
- The implemented SDK boundary supports profile lifecycle, tab creation and closure, native view attachment and visibility, basic navigation, isolated-world script execution, live favicon updates, profile favicon cache lookup, profile-scoped Omnibar autocomplete, and native page context menus.
- The macOS shell provides a borderless window, rounded content stage, docked and floating sidebar presentation, glass command bar, native application menu bar routing, and an in-memory favicon cache.
- Automated verification passes `make lint` and `make smoke`.
- Several capabilities declared in the SDK specification remain unimplemented, including stop loading, load progress, tab muting, navigation policy interception, find in page, permission prompts, downloads, page zoom, and DevTools attachment. On the client side, RiArc currently runs with a single in-memory default profile and flat tab list without persistence, Spaces, pinned tabs, folders, Archive, Split View, Peek, Little Arc, or extensions.

## Planned Direction

Work proceeds in seven milestones organized around Arc's full product surface, completing core workspace behavior and essential browser parity before secondary utilities and ecosystem extensions.

### Milestone 1: Profiles, Spaces, Folders, Pinned Pages, and Tab Lifecycle

Establish the persistent four-tier workspace model defined in [Product Model Specification](../specs/product-model.md) and Arc's exact tab rules.

- Persist Profiles, Spaces, Favorites, Pinned Tabs, nested Folders, Today Tabs, and Archives in SQLite with WAL enabled.
- Separate Profile storage partitions (cookies, local storage, cache, history, extensions, and profile-scoped Favorites) from Spaces so multiple Spaces can share one Profile or stay isolated.
- Support Favorites as a stationary top grid shared across Spaces within the same Profile, with live hover previews and unread or status corner badges.
- Implement Pinned Tabs above the divider line with separate anchor and current URLs. Navigating away from the anchor displays a faint slash between favicon and title and turns the favicon into a return-to-anchor square button on hover, alongside custom user titles and a menu action to replace the anchor URL.
- Decouple sidebar items from live web pages so cold launch restores the full sidebar tree while instantiating only the active tab. Closing a Pinned Tab or Favorite (Cmd+W) destroys its backing web contents and returns it to dormant state without deleting the sidebar entry.
- Support nested Folders up to 5 levels deep among Pinned Tabs, 8 folder color tints, custom icons or emoji, and collapse state without unloading live child tabs.
- Implement Space creation, naming, emoji or icon selection, color and gradient themes, and instant Space switching via Opt+Cmd+Left/Right with wraparound, Ctrl+1..9, footer icon bar, horizontal two-finger trackpad swipe at half finger speed with end rubber-banding, and horizontal mouse wheel.
- Match Arc's tab placement and no-empty-tab rules. Pressing Cmd+T or Cmd+N opens the Command Bar before creating a page. Links opened from a Today tab stack immediately after the source tab in order, links opened from Pinned Tabs or Favorites stack at the top of Today tabs, and Cmd+D duplicates after the source tab.
- Provide importers for Arc (Spaces, Profiles, colors, grain, folders, pinned tabs, custom titles, Split pairs, and Boosts), Chrome, and Safari.

### Milestone 2: Archive, Clear, Tab Sleep, Undo, and Recovery

Implement Arc's automatic tab cleanup, retrieval, memory management, and window-level undo.

- Auto-archive untouched Today tabs after a configurable threshold (12 hours default, 24 hours, 7 days, or 30 days) upon app activation or wake. Exempt Favorites, Pinned Tabs, the active tab, and tabs with active audio, calls, downloads, Picture-in-Picture, or unsaved drafts, and show a corner Undo toast.
- Add the Clear button on the sidebar divider line to archive all Today tabs in one step with animated row collapse, plus optional Tidy Tabs grouping of loose Today tabs into named Today folders.
- Build Recent Archives at the bottom of the sidebar and searchable through the Command Bar, alongside Cmd+Shift+T to reopen recently closed or archived tabs back to their original sidebar position.
- Implement a per-window Cmd+Z undo stack covering closed tabs, folder moves, renames, unpins, Tidy groups, and recently deleted Spaces.
- Add automatic sleep for idle background tabs that restores URL and scroll position on wake, plus a non-blocking Wait or Reload recovery card when a renderer hangs or terminates.

### Milestone 3: Essential Browser Parity and Early Switch Visibility

Complete the remaining daily browsing contracts behind the SDK boundary and eliminate tab-switch lag.

- Implement stop loading, load progress events, Find in Page (Cmd+F with match counts), Page Zoom, tab audio indicators and click-to-mute, native permission prompts (camera, microphone, geolocation, notifications), printing, and Chrome DevTools (Opt+Cmd+I).
- Build the Downloads workflow with a sidebar footer Downloads button, a hover stack of recent files showing Quick Look thumbnails, progress underlines, cancel buttons, and Finder drag-out, plus a full Downloads list (Cmd+Shift+J).
- Add Site Controls (Cmd+E or the trailing sliders icon) centralizing TLS certificate details, site permissions, zoom, site data clearing, installed extensions, and Boost toggles, along with clean URL copy (Shift+Cmd+C) and History (Cmd+Y).
- Signal engine visibility and focus immediately when a tab is selected, ahead of SwiftUI and AppKit layout passes, matching Yab's optimization that brings switch latency down to Chrome levels.

### Milestone 4: Split View, Peek, Little Arc, Multi-Window, and Routing

Deliver Arc's multi-pane layouts, lightweight preview surfaces, and cross-Space link routing.

- Split View hosts up to 4 panes (starting with 2-pane horizontal and vertical splits) inside the content stage. A split displays as a combined sidebar row with pane chips, per-pane navigation bars, an active-pane outline ring, draggable dividers that defer expensive web relayout until drag completion, sidebar drag-to-split, and Arc-exact link placement per pane.
- Peek intercepts cross-origin links from Favorites and Pinned Tabs (excluding OAuth sign-in flows), Shift-clicks on any link, and Opt+Return in the Command Bar to open a centered modal preview card over the dimmed parent page with no sidebar row. Pressing Esc or Cmd+W, clicking outside, or pinching in dismisses it, while Cmd+O or pinching out promotes the live page into Today tabs without reloading.
- Link Previews highlight links on Shift hover, pre-warm the destination, and show a lightweight summary card before clicking into Peek.
- Little Arc opens external app links and global Opt+Cmd+N requests in a compact floating window scoped to the matched Space and Profile. Pressing Cmd+W closes it back to the calling app, while Cmd+O, Ctrl+Cmd+F, or the green window button promotes the live page into the main window without reloading.
- Multi-Window and Tab Tear-Off support independent browser windows, dragging tabs between windows, and dragging a tab past the window edge to detach into a new window without reloading.
- Air Traffic Control routes incoming external links and new tabs into designated Spaces and Profiles using longest-match host, path, and wildcard rules.

### Milestone 5: Arc UI Details, Motion, and Unified Command Bar

Refine geometry, textures, animations, and keyboard navigation to match Arc's visual and tactile feel.

- Apply Arc's concentric corner system (18 pt outer window radius, 10 pt content stage with 8 to 10 pt inset, 10 pt comfortable or 8 pt compact row radius, 15 pt footer island), 164 to 500 pt resizable sidebar bounds, automatic header folding below roughly 228 pt, 15.5 pt New Tab button plate, 24 pt speaker audio plate, and Space themes with gradient blend, lightness, and grain, sand, denim, or tweed textures paired with tactile sliders.
- Maintain zero-reflow floating sidebar overlay on Cmd+S (4 pt edge hover and leftward velocity reveal, sticky hover during typing, menus, and dragging, floating edge resize, roughly 100 ms settle), and migrate the sidebar list and Space pager to AppKit scroll views with reusable cells and 0.20 s critically damped Space paging so large tab trees switch without dropped frames.
- Anchor the Command Bar at roughly 35% of viewport height, show recent tabs on empty Cmd+T, pre-select the current URL on Cmd+L, enter Actions Mode when pressing Tab in the empty field (Space-colored pill, outer glow, subtle squeeze animation, and keycap shortcuts for every command), rank open tabs, dormant pinned tabs, Spaces, bookmarks, and native actions ahead of web autocomplete, and add the Ctrl+Tab thumbnail switcher.
- Support user-remappable keyboard shortcuts with conflict checks and a warning toast when a site intercepts Cmd+S, Cmd+[ or Cmd+].

### Milestone 6: Extensions, Media Player, Capture, Dark Pages, and Boosts

Extend the SDK boundary and native client to support Chrome extensions, media controls, and page customization.

- Enable Chrome Web Store and unpacked MV3 extensions per Profile through the Chromium SDK, surfacing extension buttons, badges, popups, and shortcuts in Site Controls and an optional compact header strip.
- Render a concentric translucent Media Player island in the sidebar footer whenever audio or video plays in background tabs across any Space (artwork, scrub bar, 15-second skip, multi-player switcher, and click-to-jump), plus automatic and manual (Cmd+Shift+P) always-on-top Picture-in-Picture windows.
- Add Smart Capture (Shift+Cmd+2) with DOM-element snapping, region drag, viewport, and full-page shots framed on Space backdrop with sensitive-field redaction, Reader Mode (Opt+Cmd+R) that preserves live page state, and built-in Dark Pages (Opt+Shift+D) applied before first paint for sites without native dark styling.
- Add per-site CSS and JavaScript Boosts (compatible with Arc's Boost format) with live color, font, and element-zap editing, engine-level ad and tracker blocking (Shield) paired with persistent cosmetic hiding (Shift+Cmd+H), and userscript support.

### Milestone 7: Library, Notes and Easels, Passwords, and Ecosystem

Complete Arc's secondary surfaces and optional cross-device and engine extensions.

- Build the Library drawer unifying Archives, Downloads and captured media, History, Boosts, and Spaces overview.
- Add lightweight native Notes and visual canvas Easels for pinning live web clippings and annotations.
- Integrate password autofill cleanly with macOS Passwords, 1Password, and Bitwarden, and add optional client-side end-to-end encrypted sync for Spaces, Favorites, Pinned Tabs, and Folders across Macs.
- Evaluate adding secondary engine adapters behind `sdk/include/riarc.h` (such as WebKit for Apple Pay or FairPlay DRM) or an out-of-process SDK transport when stability or platform features require it, along with an optional local automation socket for isolated agent tabs with explicit human confirmation on irreversible actions.

## Explicit Non-Goals

- No built-in email client.
- No mandatory cloud account or proprietary AI subscription required for core browsing.

## Open Decisions

- Choose the tab-count threshold for switching the sidebar list from a single SwiftUI list to an AppKit scroll view with reusable per-row cells.
- Choose whether extension buttons sit primarily inside Site Controls or in a collapsible header strip.
- Decide whether the Chromium SDK drives Chrome's native declarativeNetRequest engine directly or runs a custom C++ filter matcher for Shield.
- Confirm priority ordering in Milestone 7 between Notes and Easels versus encrypted cross-device sync.

## Related Resources

- [0001: Unified Engine SDK Boundary](../decisions/0001-engine-sdk-boundary.md)
- [Product Model Specification](../specs/product-model.md)
- [SDK ABI Specification](../specs/sdk-abi.md)
- [Arc Reverse Engineering](../research/arc-analysis.md)
- [Yab Architecture and Feature Analysis](../research/yab-analysis.md)
