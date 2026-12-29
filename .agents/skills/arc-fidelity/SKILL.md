---
name: arc-fidelity
description: Enforce original macOS Arc visual and behavioral fidelity across RiArc UI surfaces, interactions, themes, and workflows. Activate before designing, modifying, or reviewing any client UI, AppKit chrome, SwiftUI sidebar, popover, menu, or shortcut behavior.
---

# Original macOS Arc Fidelity

Original macOS Arc is the sole visual and behavioral target for RiArc UI surfaces, chrome, spacing, icons, motion, menus, shortcuts, and browser workflows.

## 1. Replicate Original Arc Without Improvising

- Inspect ground-truth Arc references before designing or editing any UI surface: live `/Applications/Arc.app` (via `scripts/arc_parity_probe.py` or `open-computer-use`), `/Applications/Arc.app` binary symbols and `Assets.car` catalogs, local Arc reference screenshots under `references/`, archived Arc metadata under `tools/arc-archive/`, and recorded behavior in [Arc Analysis](../../../docs/research/arc-analysis.md) and [Product Model](../../../docs/specs/product-model.md).
- Match original macOS Arc geometry, visual hierarchy, typography, iconography, hit targets, hover and active states, focus rings, keyboard shortcuts, and motion timing faithfully.
- Never improvise alternative layouts, custom visual styles, decorative badges, or unrequested redesigns when original Arc defines the surface.

## 2. Never Guess From a Single Static Screenshot

- A single resting screenshot hides hover states, click targets, scrollbars, reveal animations, popovers, drag feedback, and appearance differences.
- Never guess or invent hover states, click targets, scrollbars, popovers, or motion curves from a static image. Verify them interactively against live `/Applications/Arc.app` using `scripts/arc_parity_probe.py` (or `open-computer-use`), or verify against 60/120fps screen recordings combined with `/Applications/Arc.app` binary symbols and `Assets.car` assets.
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

## 7. Live Arc Parity Probe & Visual Verification Workflow

- Automated unit tests cannot verify visual quality or Arc fidelity. Never assert layout numbers, spacing constants, colors, or copy strings in unit tests as a substitute for visual checks.
- Use `scripts/arc_parity_probe.py` to inspect live Arc and RiArc side by side. Keep all temporary output directories outside the repository (e.g. `/tmp/arc-parity/`). The tool is read-only on Arc user data and never modifies the system clipboard.
- If macOS Screen Recording or Accessibility permission is missing, report the exact permission error from `scripts/arc_parity_probe.py` and fall back to headless 2x Retina PNGs plus `probe-binary` until permission is enabled; never attempt permission workarounds.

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
