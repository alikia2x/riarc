# Reverse Engineering & Behavior Extraction Guide

This document defines how we inspect, preserve, and reverse engineer Arc's data structures, window layout, and interaction behaviors.

---

## 1. Arc Preservation & Offline Bypass

Arc for macOS is scheduled to sunset on **2026-12-22**. To keep a working local copy permanently available for behavioral reference and decompilation, we use a three-layer preservation strategy.

### 1.1 Local Archive
The preservation script at `scripts/archive-arc.sh` dumps Arc's binary headers, framework linkage, code signatures, and configuration schemas into `tools/arc-archive/`.

Key schema files preserved:
* `StorableSidebar.json`: The complete hierarchical state of all Spaces, Folders, Pinned Tabs, and Favorites.
* `StorableAuthState.json`: Authentication and onboarding state flags.
* `StorableWindows.json`: Window geometries, split layouts, and last active tab selections.

### 1.2 Offline & Killswitch Prevention
Arc's shutdown is enforced via remote cloud checks and Firebase/Firestore authentication.
To prevent local Arc from locking up or forcing a redirect after sunset:

1. **Firewall / DNS Blocking**:
   Block outgoing requests to Arc telemetry and remote killswitch endpoints in `/etc/hosts` or local proxy:
   ```text
   0.0.0.0 api.thebrowser.company
   0.0.0.0 firestore.googleapis.com
   0.0.0.0 sentry.io
   ```
2. **Prevent Auto-Updates (Sparkle)**:
   Disable Sparkle auto-updates in user defaults:
   ```bash
   defaults write company.thebrowser.Browser SUEnableAutomaticChecks -bool NO
   defaults write company.thebrowser.Browser SUAutomaticallyUpdate -bool NO
   ```
3. **Auth State Preservation**:
   `StorableAuthState.json` contains:
   ```json
   {
     "version": 1,
     "session": {
       "finishedOnboarding": true,
       "wasExistingUser": true,
       "user": { ... }
     }
   }
   ```
   Retain this file to bypass onboarding dialogs if network checks fail.

---

## 2. Arc Data Schema (`StorableSidebar.json`)

Analysis of `tools/arc-archive/schemas/StorableSidebar.json` reveals the exact data model used by Arc:

```
sidebar
 └── containers[]
      ├── [0]: global / system state
      └── [1]: user workspace container
           ├── spaces[]: Space entities (ID, title, icon, profile association)
           ├── topAppsContainerIDs[]: Favorite items pinned at the top grid
           └── items[]: Polymorphic tree items
```

### Item Data Polymorphism
Every item in `containers[1].items` possesses:
* `id`: UUID string.
* `parentID`: UUID of the parent list/container (or null for root).
* `data`: Discriminated union of item types:
  - `tab`: Represents an individual web page (`savedTitle`, `savedURL`, `color`, etc.).
  - `list`: Represents a folder or collection (`title`, `collapsed`, `childrenIDs`).
  - `itemContainer`: Container for pinned elements or split-views.

This confirms our architectural choice: **a Tab in the sidebar is simply an item metadata node, not a running web process.**

---

## 3. Reverse Engineering with REA (`morluto/rea`)

[REA (Reverse Engineer Anything)](https://github.com/morluto/rea) connects coding agents to local reverse-engineering tools (Ghidra, Hopper, radare2, `otool`, `lldb`) via Model Context Protocol (MCP).

### 3.1 Setup
Ensure Node.js is installed, then initialize REA:
```bash
npx rea-agents setup
```

### 3.2 Target Inspection Targets
When analyzing Arc's binary behavior:
* **Host Application**: `/Applications/Arc.app/Contents/MacOS/Arc`
* **Core Logic Framework**: `/Applications/Arc.app/Contents/Frameworks/ArcCore.framework/ArcCore`
* **UI Features**: Modular bundles in `/Applications/Arc.app/Contents/Resources/` (`ARC_StorableSidebar`, `ARC_CommandBar`, `ARC_LittleBrowser`).

### 3.3 Key Questions to Extract
1. **Spring Animation Parameters**: Damping, mass, and stiffness used for sidebar slide-ins and space transitions.
2. **Hit-Testing Coordinates**: The tracking rectangle thresholds used to reveal the compact sidebar on edge hover.
3. **Cross-Origin Link Routing**: Exact logic distinguishing in-place navigation from opening a modal Peek window.

---

## 4. Behavior Capture with `open-computer-use`

When binary decompilation is overkill or obfuscated, we use the local `open-computer-use` MCP server to dynamically interact with Arc and measure UI behavior:

1. **State Extraction**: Use `get_app_state` and UI element queries to measure exact padding, border radiuses, and view hierarchies.
2. **Focus Transitions**: Observe keyboard focus handling when toggling Command Bar (`Cmd+T`), switching spaces (`Cmd+1..9`), and dismissing dialogs (`Esc`).
3. **Overlay Invariants**: Verify that mouse hovering over the sidebar during active typing, contextual menus, or drag-and-drop does not dismiss the sidebar.
