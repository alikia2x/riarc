---
name: arc-fidelity
description: Enforce original macOS Arc visual and behavioral fidelity across RiArc UI surfaces, interactions, themes, and workflows. Activate before designing, modifying, or reviewing any client UI, AppKit chrome, SwiftUI sidebar, popover, menu, or shortcut behavior.
---

# Original macOS Arc Fidelity

Original macOS Arc is the sole visual and behavioral target for RiArc UI surfaces, chrome, spacing, icons, motion, menus, shortcuts, and browser workflows.

## 1. Replicate Original Arc Without Improvising

- Inspect ground-truth Arc references before designing or editing any UI surface using the standardized 3-tier Arc parity framework (`make parity-doctor`, `make parity-oracle`, `make parity-run SCENARIO=<id>`), backed by `/Applications/Arc.app` binary symbols and `Assets.car` catalogs, real-window AppKit invariants (`RealWindowUIInvariantTests`), live dual-app `/Applications/Arc.app` vs `build/Riarc.app` observation, local Arc reference screenshots under `references/`, archived Arc metadata under `tools/arc-archive/`, and recorded behavior in [Arc Analysis](../../../docs/research/arc-analysis.md) and [Product Model](../../../docs/specs/product-model.md).
- Match original macOS Arc geometry, visual hierarchy, typography, iconography, hit targets, hover and active states, focus rings, keyboard shortcuts, and motion timing faithfully.
- Never improvise alternative layouts, custom visual styles, decorative badges, or unrequested redesigns when original Arc defines the surface.

## 2. Never Guess From a Single Static Screenshot

- A single resting screenshot hides hover states, click targets, scrollbars, reveal animations, popovers, drag feedback, and appearance differences.
- Never guess or invent hover states, click targets, scrollbars, popovers, or motion curves from a static image, and never write ad-hoc `/tmp` inspection scripts. Use the standardized scenario registry in `tests/arc_parity/scenarios.json` via `scripts/arc_parity_suite.py` (and `scripts/arc_parity_probe.py` primitives when exploring new surfaces) to verify against `/Applications/Arc.app` symbols, `Assets.car` renditions, headless real-AppKit invariants, and 60fps live dual-app captures.
- Never add, remove, or revert a UI behavior until both its **resting** and **interactive** states (hover, pressed, active, dark mode, and light mode) have been checked in live Arc.

## 3. Treat External Codebases as Reference Only

- Local reference checkouts under `references/yab/` and `references/zen/` exist strictly for technical reference such as macOS API usage, window integration, or engine patterns.
- Never copy UI design, layout geometry, color palettes, icon choices, interaction models, or copy from `references/yab/` or `references/zen/` into RiArc when they differ from original macOS Arc.

## 4. Preserve User-Tuned UI

- Never overwrite, simplify, restyle, or revert user-tuned layout, spacing, visual styling, animation curves, or chrome details unless the user explicitly asks to change that surface.
- When fixing a bug or extending an adjacent component, keep existing tuned visuals and interactions intact.

## 5. Never Ship Crude Substitutes or Placeholders

- Never ship temporary stand-ins, stub dialogs, mismatched system controls, hardcoded fake data, degraded fallback chrome, missing icon states, or half-wired interactions.
- When a native control, icon asset, store capability, or SDK hook is required to replicate Arc faithfully, implement the proper underlying mechanism rather than shipping a placeholder. If a concrete capability gap blocks faithful replication, report the exact blocker and ask the user before scoping anything out.

## 6. User-Facing Microcopy Standard

- Write short, plain, action-oriented copy tailored for normal macOS users, matching Arc's natural consumer tone.
- Never leak internal engineering rules, implementation mechanics (such as process/WebContents/SQLite/TCC/payload/dry-run jargon), or defensive disclaimers into UI text, modals, tooltips, empty states, or toasts.
- Prefer direct verbs and concise sentences over multi-sentence caveats or parenthetical developer explanations.

## 7. Standardized 3-Tier Arc Observation & Parity Verification Workflow

- Automated unit tests cannot verify visual quality or Arc fidelity. Never assert layout numbers, spacing constants, colors, or copy strings in unit tests as a substitute for visual checks.
- Do NOT write throwaway `/tmp` observation scripts. Use the permanent 3-tier verification framework orchestrated by `scripts/arc_parity_suite.py` and driven by the declarative scenario registry in `tests/arc_parity/scenarios.json`:
  - **Tier 1 (Arc Oracle — Zero TCC)**: `scripts/arc_parity_oracle.py` extracts `/Applications/Arc.app` `Info.plist`, `Assets.car` catalogs (`assetutil`), linked frameworks (`otool`), and targeted UI class symbols/strings (`nm`/`strings`), caching verified results in `build/parity-report/arc-oracle.json`.
  - **Tier 2 (Real-AppKit Invariants — Headless)**: runs `build/riarc-layout-tests --suite real-ui-invariants` (and scenario-mapped suites) against real AppKit windows without requiring TCC.
  - **Tier 3 (Live Dual-App Observer — TCC Required)**: `scripts/arc_parity_live.py` pre-flights `CGPreflightScreenCaptureAccess()` and `AXIsProcessTrusted()`, attaches read-only to `/Applications/Arc.app`, launches `build/Riarc.app` with an isolated auto-cleaned `--user-data-dir`, runs declarative `live_actions` (still captures, hover/click/drag/hotkey, 60fps motion bursts), and writes side-by-side Arc-vs-RiArc PNG contact sheets to `build/parity-report/frames/<scenario_id>.png`.
- If macOS Screen Recording or Accessibility permission is missing, Tier 3 reports an explicit `blocked_tcc` verdict with exact System Settings paths (`python3 scripts/arc_parity_suite.py doctor --open-tcc-settings`). Never attempt permission workarounds or treat `blocked_tcc` as a pass.

### Mandatory Verification Commands

1. **Check 3-tier readiness and TCC status**:

```bash
make parity-doctor
# Or with System Settings helper if TCC permissions are missing:
python3 scripts/arc_parity_suite.py doctor --open-tcc-settings
```

2. **Extract and verify Tier 1 `/Applications/Arc.app` ground truth (zero TCC)**:

```bash
make parity-oracle
```

3. **Run scenario parity verification (Tier 1 + Tier 2, plus Tier 3 with `LIVE=1` / `--live`)**:

```bash
# Run Tier 1 + Tier 2 for a specific scenario:
make parity-run SCENARIO=folder_hover_preview

# Run Tier 1 + Tier 2 + Tier 3 live dual-app comparison and inspect build/parity-report/frames/<id>.png:
make parity-run SCENARIO=folder_hover_preview LIVE=1

# Direct CLI form with full flags:
python3 scripts/arc_parity_suite.py run --scenario folder_hover_preview --tier 1,2,3 --live
```

Outputs are written to `build/parity-report/report.json`, `build/parity-report/summary.md`, `build/parity-report/arc-oracle.json`, and `build/parity-report/frames/<scenario_id>.png`. Always inspect generated side-by-side PNGs directly with `read_file`.

### Low-Level Interactive Primitives (`scripts/arc_parity_probe.py`)

When exploring a brand-new Arc surface before registering it as a permanent scenario in `tests/arc_parity/scenarios.json`, use the underlying `scripts/arc_parity_probe.py` primitives directly (keeping any scratch files outside the repository, e.g. `/tmp/arc-parity/`):

### Ground-Truth Bundle, Asset, and Symbol Lookup

Inspect `Assets.car` renditions, resource bundles, and Swift/ObjC symbols directly in `/Applications/Arc.app`:

```bash
python3 scripts/arc_parity_probe.py probe-binary \
  --app /Applications/Arc.app \
  --query "SidebarPlusButton"
```

### Window & Accessibility Hierarchy Inspection

Discover window ID, logical bounds, Retina backing scale, dark/light appearance, and `AXUIElement` nodes around a region (`sidebar`, `toolbar`, `popover`, `modal`, `full`, or `x,y,w,h`):

```bash
python3 scripts/arc_parity_probe.py inspect-app \
  --app "Arc" \
  --region sidebar \
  --max-depth 5
```

### Static 2x Retina Capture & Side-by-Side Contact Sheet

Capture matched regions from live `Arc` and `RiArc`, then generate a labeled 2x Retina side-by-side contact sheet and inspect it directly with `read_file`:

```bash
python3 scripts/arc_parity_probe.py capture-window \
  --app "Arc" \
  --crop 0,0,260,800 \
  --out /tmp/arc-parity/arc-sidebar.png

python3 scripts/arc_parity_probe.py capture-window \
  --app "RiArc" \
  --crop 0,0,260,800 \
  --out /tmp/arc-parity/riarc-sidebar.png

python3 scripts/arc_parity_probe.py compare \
  --arc /tmp/arc-parity/arc-sidebar.png \
  --riarc /tmp/arc-parity/riarc-sidebar.png \
  --out /tmp/arc-parity/sidebar-compare.png \
  --diff-out /tmp/arc-parity/sidebar-diff.png
```

### Interactive Hover, Click, Scroll, and Popover Verification

Drive deterministic window-relative sequences (`activate`, `hover`, `click`, `double_click`, `right_click`, `scroll`, `key`, `wait`, `capture`) to capture resting, hover, and pressed/open states in one run:

```bash
python3 scripts/arc_parity_probe.py interact-and-capture \
  --app "Arc" \
  --out-dir /tmp/arc-parity/spacebar-hover \
  --steps '[
    {"action": "activate", "wait_ms": 150},
    {"action": "capture", "name": "resting", "crop": "0,640,260,120"},
    {"action": "hover", "x": 110, "y": 710, "wait_ms": 200},
    {"action": "capture", "name": "hover", "crop": "0,640,260,120"},
    {"action": "click", "x": 110, "y": 710, "wait_ms": 250},
    {"action": "capture", "name": "clicked", "crop": "0,640,260,120"}
  ]'
```

### 60/120fps Animation Recording & Motion Curve Extraction

Record a triggered interaction clip and extract per-frame ROI pixel deltas, Y-translation, spring overshoot, scale, and opacity curves instead of guessing animation timings:

```bash
python3 scripts/arc_parity_probe.py interact-and-capture \
  --app "Arc" \
  --out-dir /tmp/arc-parity/space-switch \
  --steps '[
    {"action": "activate", "wait_ms": 150},
    {
      "action": "record_video",
      "name": "space_switch",
      "duration_ms": 1200,
      "crop": "0,640,260,120",
      "pre_roll_ms": 150,
      "trigger": {"action": "click", "x": 110, "y": 710}
    }
  ]'

python3 scripts/arc_parity_probe.py analyze-motion \
  --video /tmp/arc-parity/space-switch/space_switch.mov \
  --roi 0,0,520,240 \
  --out-dir /tmp/arc-parity/space-switch-motion \
  --format markdown
```
