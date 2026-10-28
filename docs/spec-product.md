# Product Specification: Arc Workflow & Interaction Model

This document defines the functional behavior, data state machine, and interaction specifications for the native client.

---

## 1. Core Entity State Machine

The product hierarchy separates persistent user organization from ephemeral browser tabs:

```
Profile (Independent cookie/storage identity)
 └── Space (Work context, visual theme, sidebar tree)
      ├── Favorites (Global or top-grid pinned items)
      ├── Pinned Tabs & Folders (Durable bookmark-tab hybrid)
      └── Today Tabs (Unpinned, ephemeral browsing queue)
```

### 1.1 Item vs Live Tab Decoupling

| Entity | Durability | Underlying Engine Attachment | Lifecycle |
|---|---|---|---|
| **Pinned Tab** | Permanent (SQLite) | `ri_handle?` (0 if dormant) | Never disappears on close (`Cmd+W`). Closing releases memory; clicking lazily instantiates. |
| **Folder** | Permanent (SQLite) | None (Pure container) | Organizes Pinned Tabs and subfolders. Collapsing hides children without unloading them. |
| **Today Tab** | Ephemeral | Active `ri_handle` | Regular browsing tab. Closing removes it from sidebar and stores it in Recent Archives. |

### 1.2 URL Semantics for Pinned Tabs
Every Pinned Tab maintains two distinct URL properties:
1. **`anchorURL`**: The fixed reference URL established when the item was pinned.
2. **`currentURL`**: The page URL currently being navigated within the live tab.

Behavioral rules:
* Navigating within a pinned tab changes `currentURL`, but leaves `anchorURL` untouched.
* Double-clicking the pin icon or selecting "Reset to Anchor" navigates back to `anchorURL`.
* Closing the page (`Cmd+W`) destroys the live web view, clears `currentURL`, and resets state to dormant. The next click opens `anchorURL`.
* "Replace Pinned URL" explicitly updates `anchorURL` to the current page location.

---

## 2. Interaction Specifications

### 2.1 Borderless Content Stage & Theme
* The native window has no traditional macOS title bar or top tab strip.
* The web content is housed inside a dedicated stage with rounded corners (corner radius: 10pt) and an inset margin (8–10pt) revealing the Space's theme background.
* The background renders a subtle dynamic gradient or glass material (`NSVisualEffectView`) tied to the active Space.

### 2.2 Compact Mode (Zen-Style Immersive Sidebar)
* **Pinned State (`Cmd+S` toggle)**: The sidebar sits alongside the content stage in a standard horizontal split.
* **Compact / Auto-Hide State**:
  - The sidebar collapses to 0pt width; the content stage expands to occupy the entire window.
  - Moving the cursor to the left window edge (tracking area threshold: 4pt) smoothly slides the sidebar in as a floating overlay (`CASpringAnimation`).
  - **Zero-Reflow Rule**: The floating overlay hovers above the web view. It MUST NOT resize or reflow the underlying `NSView`, avoiding jank or layout thrashing.
  - **Sticky Hover Invariant**: The overlay must not dismiss if the user is actively typing, navigating menus, dragging an item, or interacting with an autocomplete popup.

### 2.3 Command Bar (`Cmd+T` / `Cmd+L`)
* Pressing `Cmd+T` (New Tab) or `Cmd+L` (Focus Location) summons a centered modal panel.
* Capabilities:
  - Direct URL entry and search engine queries.
  - Fuzzy-search over open tabs, pinned tabs, and browsing history.
  - Action commands (Switch Space, New Folder, Clear Unpinned Tabs).
* Dismissing via `Esc` cleanly restores focus to the previously active web view.

### 2.4 Peek Modal Windows
* When clicking an external link from a Pinned Tab (or holding `Shift` while clicking):
  - Rather than opening a new tab in the sidebar, the browser presents a centered modal **Peek Card**.
  - The Peek card floats over the active page with a dimmed backdrop.
  - Pressing `Esc` or clicking outside dismisses and destroys the Peek view immediately.
  - An action button ("Open in Today Tabs") allows converting the Peek view into a regular tab in the sidebar.

---

## 3. Data Persistence & Recovery

1. **Storage Engine**: SQLite with Write-Ahead Logging (WAL).
2. **Crash Resilience**:
   - Every sidebar reorganization (moving pins, creating folders, renaming) is committed synchronously in an SQLite transaction.
   - On application startup, the entire sidebar tree is restored immediately from SQLite.
   - Only the single active tab is instantiated into Chromium; all other tabs remain dormant until explicitly clicked. Cold startup with 500 pinned tabs instantiates only 1 renderer process.
