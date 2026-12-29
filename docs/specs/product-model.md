# Product Model Specification

- DocType: reference
- Reviewed: false
- Updated: 2026-12-29

RiArc separates durable workspace organization from runtime browser tabs and defines consistent rules for sidebar entities, multi-pane views, link routing, and SQLite persistence.

## Core Entity State Machine

The workspace hierarchy separates persistent user organization from ephemeral browser tabs:

- **Profile**: Independent cookie, cache, history, password, autofill, and extension storage identity (`ProfileRecord`).
- **Space**: Named work context belonging to a Profile with a custom icon, `SpaceTheme` visual styling, active selection, and sidebar tree (`SpaceRecord`). Multiple Spaces can share one Profile.
- **Favorites**: Profile-wide stationary top grid shared across all Spaces of the same Profile (`SidebarSection.favorites`).
- **Pinned Tabs and Folders**: Durable bookmark-tab hybrids (`SidebarSection.pinned`) organized into nested Folders (`SidebarItemKind.folder`).
- **Today Tabs**: Ephemeral browsing queue (`SidebarSection.today`) subject to Auto-Archive and Clear.
- **Split Group**: Persisted multi-pane layout (`SplitGroupRecord`) binding two or more sidebar items within a Space with a horizontal or vertical `SplitOrientation` and normalized pane ratios.
- **Archive**: Snapshot of closed, cleared, or auto-archived Today tabs (`ArchiveRecord`) preserving the original Space, section, parent folder, and sort order for restoration.
- **Download**: Persistent record of profile downloads (`DownloadRecord`) tracking file path, source URL, byte progress, MIME type, and state.
- **Import Provenance**: Deduplication ledger (`import_provenance`) tracking source browser, source profile, source item ID, and normalized URL for idempotent re-imports.

### Item and Live Tab Decoupling

The table below maps each workspace entity to its persistence scope, runtime engine attachment, and lifecycle rules.

| Entity | Durability | Engine Attachment | Lifecycle |
| :--- | :--- | :--- | :--- |
| Favorite | Permanent (SQLite, per Profile) | Optional `ri_handle` (0 if dormant) | Shared across Spaces in the Profile. Closing unloads the live tab while keeping the tile. |
| Pinned Tab | Permanent (SQLite, per Space) | Optional `ri_handle` (0 if dormant) | Closing releases memory and resets to dormant. Clicking instantiates `anchorURL`. |
| Folder | Permanent (SQLite, per Space) | None | Organizes Pinned Tabs and subfolders. Collapsing hides children without unloading live tabs. |
| Today Tab | Ephemeral (SQLite until archived) | Active `ri_handle` (0 if sleeping) | Closing or Auto-Archive removes it from the sidebar and records an Archive entry. |
| Split Group | Permanent while panes remain | One `ri_handle` per active pane | Combines member tabs into one sidebar row and a split stage layout. Dissolves when reduced to one pane. |
| Archive | Permanent (SQLite, per Profile) | None | Searchable in Recent Archives, Library, and Command Bar. Restores to original Space and position. |

### URL Semantics for Pinned Tabs

Every Pinned Tab maintains two distinct URL properties:

1. `anchorURL`: The fixed reference URL established when the item was pinned.
2. `currentURL`: The page URL active within the live tab.

Behavioral rules:

- Navigating within a Pinned Tab updates `currentURL` and leaves `anchorURL` unchanged.
- Clicking the away-from-anchor indicator or selecting Reset to Anchor navigates back to `anchorURL`.
- Closing the page (Cmd+W) destroys the live web view, clears `currentURL`, and marks the item dormant. The next selection opens `anchorURL`.
- Selecting Replace Pinned URL updates `anchorURL` to the active page location.
- Mute state (`is_muted`), saved scroll coordinates (`saved_scroll_x`, `saved_scroll_y`), and sleep state (`is_sleeping`) persist on the sidebar item record so woken or reopened tabs restore audio and scroll state.

## Interaction Specifications

### Borderless Content Stage and Theme

- The native window omits the traditional macOS title bar and top tab strip.
- Web content sits inside a dedicated stage with rounded corners (6pt corner radius) and an inset margin (8pt) revealing the active Space theme.
- The background renders a dynamic solid, gradient, or translucent glass material (`SpaceTheme`) tied to the active Space.

### Compact Mode and Floating Sidebar

Pinned state (toggled with Cmd+S):

- The sidebar sits alongside the content stage in a resizable horizontal split.

Compact or auto-hide state:

- The sidebar collapses to 0pt width and the content stage expands to occupy the window.
- Moving the cursor to the left window edge (10pt bezel or top-left corner zone) slides the sidebar in as a 5pt-inset floating overlay.
- Zero-reflow invariant: The floating overlay hovers above the web view without resizing or reflowing the underlying content view.
- Sticky hover invariant: The overlay remains open while the user types, interacts with menus or popovers, drags an item, or navigates autocomplete results.

### Split View

- Two or more tabs within a Space can be arranged side by side horizontally or vertically inside the content stage (`StagePaneView`).
- Member tabs render as a combined row in the sidebar and share a `SplitGroupRecord` storing `orientation` and pane `ratios_json`.
- Users create splits by dragging a tab onto the left, right, top, or bottom edge of the stage (`StageSplitDropOverlayView`) or from sidebar and menu commands.
- Each pane maintains its own navigation focus, find bar, and security state while sharing the Space context.

### Command Bar (Cmd+T and Cmd+L)

Pressing Cmd+T (New Tab) or Cmd+L (Focus Location) opens a centered modal panel over the content stage.

- Supports direct URL entry, search engine queries, Chromium omnibar completions, and extension omnibox keywords.
- Merges local archive matches with profile-scoped omnibar results and resolves website favicons from the profile favicon cache.
- Dismissing with Esc restores focus to the active web view.

### Peek Modal Previews

Clicking a cross-origin link from a Favorite or Pinned Tab, or holding Shift while clicking a link, presents a centered modal Peek card over the dimmed parent page (`StagePeekCardView`).

- Intercepted before commit through the SDK navigation policy contract.
- Pressing Esc or clicking outside dismisses and destroys the Peek view.
- Selecting Open in Today Tabs promotes the live web view into a regular Today tab without reloading.

### Little Arc and Air Traffic Control

- External links from other macOS applications and quick-lookup commands can open in a floating Little Arc window (`LittleArcWindowController`).
- A Little Arc window can be dismissed back to the calling application or promoted into any Space without reloading the page.
- Air Traffic Control rules (`AirTrafficControlRule`) match URL patterns to route external links either into a designated Space or into a Little Arc window for a chosen Profile.

### Recent-Tab Switcher HUD

- Pressing Ctrl+Tab opens a centered MRU switcher HUD (`TabSwitcherHUDView`) displaying recent tabs with live downscaled thumbnails and favicons.
- Releasing Ctrl switches directly to the highlighted tab without rearranging the sidebar tree.

### Sidebar Surfaces and Native Web Platform Prompts

- **Mini Player**: A translucent footer card (`SidebarMiniPlayerView`) surfaces background audio or video playback across Spaces with play/pause, previous/next track, mute, Picture-in-Picture, and jump-to-tab controls.
- **Library and Unlimited History**: The Library view (`SidebarLibraryView`) and full History view (`StageFullHistoryView`) unify Archives, Downloads, captured media, and paginated Chromium browsing history without a 90-day expiration limit.
- **Native Prompts and Capture**: Permission requests, HTTP authentication challenges, JavaScript dialogs, `beforeunload` confirmations, password save/update prompts, autofill address/card prompts, extension install/uninstall prompts, and viewport/full-page/portrait page capture render as native AppKit or SwiftUI overlays on the stage.

## Data Persistence and Recovery

1. **Storage engine**: Workspace metadata uses SQLite schema v11 (`client/macos/Store/WorkspaceStore+Migrations.swift`) with Write-Ahead Logging (WAL) and foreign-key enforcement enabled.
2. **Engine-backed browser data**: Browsing history, site permissions, cookies, passwords, autofill profiles, and MV3 extensions live in Chromium's profile storage rather than being mirrored into workspace SQLite tables.
3. **Crash resilience and cold startup**:
   - Every sidebar mutation (moving pins, creating folders, renaming, editing splits, archiving) commits synchronously inside an SQLite transaction.
   - On launch, the complete sidebar tree restores immediately from SQLite.
   - Only the active tab (or active Split Group panes) instantiates into Chromium on cold startup. All other pinned and favorite tabs remain dormant until selected.
