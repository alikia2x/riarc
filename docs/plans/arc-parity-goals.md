# RiArc Arc Parity, Exploratory Testing, and Architecture Goals

- DocType: plan
- Status: Planned
- Reviewed: false
- Updated: 2026-12-31

RiArc targets exact visual, motion, dynamic layout, and interaction parity with original macOS Arc while maintaining a modular native architecture and zero-interference automated verification.

## Current State

Core subsystems from Milestones 1 through 7 in [RiArc Roadmap](roadmap.md) are implemented on Chromium `159.0.8154.113`, SQLite schema v12, and a native AppKit sidebar host.

### Landed Parity and Architecture Work

The table below summarizes the major work already landed in the repository.

| Area | Landed Scope |
| :--- | :--- |
| Native AppKit sidebar and overlays | Replaced SwiftUI sidebar lists with AppKit `SpaceBarView`, `FavoritesCollectionView`, `SpaceHeaderView`, `SidebarOutlineView`, unified drag coordinator, single-panel `DragPreviewOverlay`, `AnchoredPanelPresenter`, and `WindowOverlayController`. |
| Core runtime and persistence | Extracted `EngineGateway`, FIFO `EngineEventQueue`, `WindowTabPartitioner`, `AppCore`, `WorkspaceController`, `WindowManager`, `WindowSession`, `StageReconciler`, atomic multi-window `adoptTab`, `SQLiteDatabase` backups, schema v12 `window_sessions`, and `FaviconDecodeWorker`. |
| Oversized SwiftUI leaf split | Decomposed Theme Picker, History, Settings, Spaces Board, and Modal views into focused modules. |
| Visual and interaction parity fixes | Landed 1:1 Arc sidebar geometry and vectors, official MIT Ionicons for all 56 Space icons, Space-tinted + menu, neutral system-appearance Folder Hover Preview with hover dwell, left-center pop-out animation, and right-click dismissal, system-appearance frosted glass Inline URL Bar and Command Bar (`ArcPopoverGlassSurfaceView`), trackpad swipe coordinate-flip and band-isolation fix, and Arc tab-close animation. |
| Test harness and host isolation | Pruned UI-metric mirror tests, replaced 36 duplicated mock hosts with shared `TestSDKHost`, added 17 real-window UI invariants in `tests/macos/RealWindowUIInvariantTests.swift`, built the 3-tier parity suite in `scripts/arc_parity_suite.py`, and isolated smoke-test downloads from `~/Downloads`. |

### Active Backlog

The following open items track current parity, testing, and cleanup work.

- Inline URL Bar dynamic width: replace fixed width with original Arc's dynamic URL-length width calculation clamped between its real minimum and maximum bounds, verified across empty, short, medium, and long URLs.
- Ten-domain full UI re-audit remediation: resolve all confirmed P0, P1, and P2 defects uncovered across the five parallel offscreen re-audit streams covering Chrome and URL Bars (including Cmd+S sidebar collapse frame-1 teleport, Inline URL Bar vertical resize detachment, narrow 220pt Developer Mode toolbar overflow, resting URL bar invisible trailing button width loss, Command Bar compact-window row clipping and fractional Y coordinates, Dark Mode badge contrast, resting traffic light halo rings, Native Fullscreen left clearance, and Site Controls popover migration), Sidebar Core (Favorites, Space Header, Folders, Folder Hover Preview, tab close and drawer animations), Drag and Drop plus Space Bar (including Split-row `.after` drop targeting, narrow + menu wrapping, cross-theme mid-swipe ink polarity, empty Today drop indicators, single-tab split preview side mismatch, and narrow Space Bar icon shrinking), Popovers and Stage (Icon Picker, Theme Picker, Modals, Tab Switcher, Split View, Peek, Little Arc, Find Bar, Mini Player), and Library, Full History, Settings, Import, Menus, and Extensions.
- Isolated zero-interference exploratory GUI testing: finalize and deploy an isolated macOS GUI execution setup so real interactive testing runs against live `/Applications/Arc.app` and live `build/Riarc.app` without touching the user's host desktop, mouse, keyboard focus, clipboard, `UserDefaults.standard`, or `~/Downloads`.
- Remaining architecture cleanup (scheduled after interactive UI parity is verified solid): complete legacy coordinator deletion (removing the 18 remaining `BrowserSessionCoordinator` facade files, legacy adapters, and remaining singletons after finishing `TestBrowserHarness` test migration) and complete the SwiftPM 4-library split plus modular executable test runners.

## Planned Direction

Work is governed by four durable goals that apply across all implementation, testing, and refactoring phases.

### Goal 1: Exact 1:1 Original macOS Arc Fidelity

Original `/Applications/Arc.app` is the primary visual, motion, layout, and interaction reference across every browser surface. Reference projects such as Yab or Zen may inform secondary engineering ideas but never override Arc behavior.

- Match `/Applications/Arc.app` across Window and Sidebar Chrome, docked and floating sidebar geometry, desaturated resting traffic lights that color on hover, top-bezel loading progress bars, persisted sidebar width, Favorites grid (maximum 3 columns with 1, 2, and 3 column reflow and pin-before-favorites drag thresholds), Space Header (transparent at rest, full-bleed drop target, menu-initiated inline rename), Pinned tabs, bold Folders, Today tabs, Split rows, Folder Hover Preview (neutral system Light or Dark appearance independent of Space theme, border, hover dwell delay, left-center pop-out scale and opacity motion, auto-focused search, immediate dismissal on right-click), Inline URL Bar and Command Bar (crystal-clear macOS system-appearance frosted glass independent of Space theme, translucent backdrop bleed, dual rim border, high-contrast Space-tinted selection pill and URL highlight, instant 0ms open and close with zero entrance animation, fixed visible list height and top anchor in Command Bar without scrollbars, and dynamic URL-length width clamping in Inline URL Bar), Drag and Drop (smooth card morphing with zero cross-zone flicker, direct landing transform into the target cell, smooth Space icon drag reordering, and 3-tier dynamic Space Bar without horizontal truncation), Trackpad Space Swipe (zero vertical drift, stationary top toolbar, URL bar, and Space Bar, with Favorites stationary on intra-profile swipe and sliding only on cross-profile swipe), Space-tinted + menu, Popovers and Modals (matching exact animation timing and pointer hit alignment), Split View, Peek, Little Arc, Find Bar, Library, Unlimited History, Import, Settings (fixed-size window, search engine controls, and General archive and sleep settings), Main Menu Bar (including Quit Confirmation), Mini Player, and MV3 Extensions.
- Inspect Arc's dynamic sizing, positioning, and visibility logic rather than copying single static constants. Every adaptive control must respond accurately to text length, item count, scroll offset, sidebar width, window size, and system appearance.
- Generalize Arc's design language cleanly to intentional RiArc enhancements (such as manual Tab Sleep, Unlimited History, Software Updates, and multi-browser Import with all categories selected by default and faithful Space migration) without inventing unsolicited chrome, unrequested badges, permanent close buttons, or double-click behaviors absent from Arc.
- Preserve exact product casing as RiArc in all user-facing strings, bundle metadata, Keychain entries, comments, and documentation. Deliver production-grade solutions rather than temporary substitutes.

### Goal 2: Zero-Interference, Open-Ended Exploratory Real-App Testing

Automated UI verification must discover real visual and interaction bugs the way a human user discovers them, while guaranteeing zero interference with the user's machine.

- Run open-ended, human-style exploratory journeys against both live `/Applications/Arc.app` and live `build/Riarc.app` rather than relying solely on rigid single-sample scripts. Journeys must chain real interactions (navigating short and long URLs, opening the Inline URL Bar and Command Bar, hovering folders and right-clicking, dragging across zones, swiping between same-profile and cross-profile Spaces, resizing windows, and toggling popovers).
- Exercise boundary input variants on every surface: empty, short, medium, and very long text or URLs, 0, 1, few, and many items, narrow, default, and wide windows and sidebars, Light, Dark, and Colorful Space themes across both macOS Light and Dark appearances, and mid-gesture or mid-animation frames.
- Enforce strict zero-interference host isolation across all test tiers (`make test`, `make smoke`, `make parity-run`, and live exploratory sessions). Automated runs must never move the user's cursor, steal keyboard focus, raise onscreen windows on the user's active desktop, modify `NSPasteboard.general`, mutate `UserDefaults.standard`, or write files into `~/Downloads` or `~/Desktop`.

### Goal 3: Production-Grade Code Architecture and Behavioral Tests

Code structure and test suites must remain modular, clean, and reliable as the browser scales.

- Keep `sdk/include/riarc.h` (C ABI v2) and `sdk/chromium/` decoupled and kernel-upgrade resilient.
- Eliminate god-files, deep conditional nesting, duplicated state machines, and ad-hoc workarounds across `client/macos/`.
- After interactive UI parity is verified solid, finish the remaining architecture cleanup phases: delete the 18 legacy `BrowserSessionCoordinator` facade files and remaining singletons once test migration onto `TestBrowserHarness` is complete, split `client/macos/` into the 4-library acyclic SwiftPM DAG (`CRiArcSDK`, `RiArcDomain`, `RiArcCore`, `RiArcUI`, plus `RiArcApp` and `RiArcClientLib` with `RiArcUI` forbidden from importing `CRiArcSDK` or `SQLite3`), and split `tests/macos/` into modular executable test runners (`RiArcDomainTestsRunner`, `RiArcCoreTestsRunner`, `RiArcUITestsRunner`).
- Keep automated tests focused strictly on external behavioral invariants: SQLite persistence and migrations, C ABI layout and re-entrancy safety, crash and cancellation handling, host resource isolation, and rendered real-window UI invariants. Do not add tautological UI-metric mirror tests, and never weaken or delete existing test assertions to make a code edit pass.

### Goal 4: Execution, Verification, and Repository Discipline

Engineering execution must stay parallel, visually verified, and cleanly tracked in version control.

- Delegate multi-step work in parallel through coordinator orchestration so independent audits, fixes, and verifications run concurrently without bottlenecking on serial execution. Route concrete bug reports and missing basic behaviors directly to write-enabled implementers.
- Require 2x Retina visual verification (compared side-by-side with original Arc where applicable) before accepting UI, icon, layout, or motion fixes. Keep `make lint`, `make client`, `make package`, strict `codesign`, `make smoke`, and `make parity-run` passing before concluding changes.
- Isolate every unit of work on a fresh described Jujutsu (`jj`) revision, verify diffs with `jj diff --git --no-pager`, and leave a clean empty `@` revision on top after completing work.

## Open Decisions

- Select the isolated macOS GUI runtime (such as a headless `Virtualization.framework` macOS VM or an isolated secondary Screen Sharing session) for zero-interference live exploratory runs against `/Applications/Arc.app` and `build/Riarc.app`, balancing Chromium GPU rendering fidelity, trackpad swipe injection, disk footprint, and reproducibility.
- Confirm the cutover timing for legacy `BrowserSessionCoordinator` deletion and the 4-library `client/macos/Package.swift` split once the current ten-domain parity remediation pass finishes.
- Evaluate future history capabilities beyond unlimited retention, including full browsing-action timelines and local page-content search indexing.

## Related Resources

- [RiArc Roadmap](roadmap.md)
- [Product Model Specification](../specs/product-model.md)
- [SDK ABI Specification](../specs/sdk-abi.md)
- [Contributor and Agent Guide](../../AGENTS.md)
- [Arc Parity Verification Suite](../../scripts/arc_parity_suite.py)
- [Real-Window UI Invariant Tests](../../tests/macos/RealWindowUIInvariantTests.swift)
