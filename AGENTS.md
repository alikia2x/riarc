# AGENTS.md - Contributor & Agent Engineering Guide

Welcome to **riarc**. This guide defines the core mission, architectural invariants, code quality standards, and documentation guidelines for all agents and contributors. Read this before designing, implementing, or modifying anything in this repository.

---

## 1. Project Mission & Identity

**riarc** is a native macOS browser engineered to replicate and evolve the Arc browser workflow.

Our foundational principles:
1. **Native macOS Excellence**: Built with AppKit and modern Swift. UI animations (spring physics, non-reflow compact sidebar overlays, borderless rounded stage) must feel first-class on Apple Silicon and ProMotion (120Hz).
2. **Decoupled Data Architecture**: Workspaces (Spaces), Profiles, Pinned Tabs, and Folders exist as permanent, durable records in SQLite. Running Chromium web pages are ephemeral runtime attachments.
3. **Inversion of Control (ADK Pattern)**: Chromium runs strictly as a headless rendering and browser-services host. All native windowing, command routing, and tab organization belong to the AppKit client.
4. **Resilient Kernel Upgrades**: Upgrading the underlying Chromium version MUST NOT require code changes in the upper-layer native client or contract test harness.

---

## 2. Architectural Invariants

Agents and contributors must never violate the following boundaries:

```
┌────────────────────────────────────────────────────────┐
│               AppKit / Swift Native Client             │
│        (Window, Sidebar, Command Bar, Workspaces)      │
└───────────────────────────┬────────────────────────────┘
                            │ Pure C ABI (sdk/include/riarc.h)
┌───────────────────────────▼────────────────────────────┐
│                    Riarc Chromium SDK                  │
│             (ri_sdk.mm, WebContents Adapter)           │
└───────────────────────────┬────────────────────────────┘
                            │
┌───────────────────────────▼────────────────────────────┐
│                      Chromium Core                     │
│      (ProfileManager, Network, GPU, Sandboxed Renderers)│
└────────────────────────────────────────────────────────┘
```

1. **Window Ownership**: Chromium NEVER creates top-level windows in SDK mode. The host injects `--no-startup-window`, suppresses default Chrome UI, and passes `WebContentsViewCocoa` (`NSView*`) to the client.
2. **Pure C ABI Boundary (`sdk/include/riarc.h`)**:
   - The native client NEVER includes Chromium headers or links against Chromium C++ symbols.
   - Communication across the boundary occurs strictly via versioned function tables, 64-bit opaque integer handles (`ri_handle`), and plain value structs.
3. **Item vs Live Tab Decoupling**:
   - An item (Pin, Folder, Favorite) exists independently of whether its web page is instantiated.
   - Closing a pinned tab (`Cmd+W`) destroys its Chromium `WebContents` to reclaim resources, but the item NEVER disappears from the sidebar.
   - Clicking an uninstantiated item lazily creates the live tab from `anchorURL`.
4. **Profile Isolation**:
   - Profiles are the fundamental security and storage boundary (Cookie, LocalStorage, IndexedDB, History).
   - Spaces belong to a Profile. Switching Spaces within the same Profile preserves authentication states. Switching Profiles switches storage contexts completely.

---

## 3. Reference Assets & Tooling

When implementing features, inspect existing reference projects before writing code:
* **Reference Repositories** (`/Users/alikia/Code/Reference/`):
  - `Crest`: Reference implementation for AppKit/SwiftUI bridging to Chromium via C ABI.
  - `Stedding`: Reference implementation for Chromium tab lifecycle and browser services.
  - `Zen`: Reference implementation for compact vertical tabs and pinned tab state machines.
* **Local Arc Preservation & Reverse Engineering**:
  - Live local app: `/Applications/Arc.app`
  - Frozen schemas & metadata: `tools/arc-archive/`
  - Arc's data model reference: `tools/arc-archive/schemas/StorableSidebar.json`
  - Analysis workflows (REA, `open-computer-use`, binary inspection): see `docs/reverse-engineering.md`.

---

## 4. Coding Standards

1. **Language Split**:
   - **Chromium SDK & Bridge**: Objective-C++ (`.mm`) / C++20.
   - **Native Client UI & Logic**: Modern Swift & AppKit. SwiftUI may be used for standalone auxiliary views (e.g., settings panels), but hot-path window and content hierarchy must remain AppKit.
   - **Harness & Automation**: Python 3.11+ / Shell (`zsh` / `bash`).
2. **Strict Encapsulation**:
   - Never expose `content::WebContents*`, `Profile*`, or internal C++ pointers to client code.
   - Always retain generation tokens and handle-validation to prevent dangling callbacks when tabs or profiles are closed.
3. **Thread Safety**:
   - All SDK API calls and client callbacks execute on the browser UI / AppKit main thread.
   - Long-running disk or network operations must not block the main thread.
4. **Language Rule**:
   - **Strictly English**: All code, symbol names, comments, docstrings, commit messages, and documentation files MUST be written in English.

---

## 5. Documentation Standards (Anti-Slop Guidelines)

To prevent documentation rot and maintain engineering rigor:
1. **Evergreen Over Ephemeral**:
   - Never write personal logs, bug-hunting narratives, or daily diary entries into architectural or specification files (*e.g., "Yesterday we fixed a blank window bug..."*).
   - Document **invariants, state transitions, API contracts, and usage instructions**.
2. **Zero Defensive Disclaimers**:
   - Eliminate AI defensive filler (*e.g., "This does not guarantee...", "We cannot promise...", "This is not an endorsement..."*). State concrete capabilities and limitations plainly.
3. **No Phantom Links or Fake Personas**:
   - Link only to files and symbols that actually exist in the repository.
   - Never use fictional personas or AI agent names in specifications.
4. **Clarity and Density**:
   - Use tables, type definitions, ASCII/Mermaid flowcharts, and clear step-by-step instructions.
