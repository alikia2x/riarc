---
name: arc-fidelity
description: Enforce original macOS Arc visual and behavioral fidelity across RiArc UI surfaces, interactions, themes, and workflows. Activate before designing, modifying, or reviewing any client UI, AppKit chrome, SwiftUI sidebar, popover, menu, or shortcut behavior.
---

# Original macOS Arc Fidelity

Original macOS Arc is the sole visual and behavioral target for RiArc UI surfaces, chrome, spacing, icons, motion, menus, shortcuts, and browser workflows.

## 1. Replicate Original Arc Without Improvising

- Inspect ground-truth Arc references before designing or editing any UI surface: local Arc reference screenshots under `references/`, archived Arc metadata under `tools/arc-archive/`, and recorded behavior in [Arc Analysis](../../../docs/research/arc-analysis.md) and [Product Model](../../../docs/specs/product-model.md).
- Match original macOS Arc geometry, visual hierarchy, typography, iconography, hit targets, hover and active states, focus rings, keyboard shortcuts, and motion timing faithfully.
- Never improvise alternative layouts, custom visual styles, decorative badges, or unrequested redesigns when original Arc defines the surface.

## 2. Treat External Codebases as Reference Only

- Local reference checkouts under `references/yab/` and `references/zen/` exist strictly for technical reference such as macOS API usage, window integration, or engine patterns.
- Never copy UI design, layout geometry, color palettes, icon choices, interaction models, or copy from `references/yab/` or `references/zen/` into RiArc when they differ from original macOS Arc.

## 3. Preserve User-Tuned UI

- Never overwrite, simplify, restyle, or revert user-tuned layout, spacing, visual styling, animation curves, or chrome details unless the user explicitly asks to change that surface.
- When fixing a bug or extending an adjacent component, keep existing tuned visuals and interactions intact.

## 4. Never Ship Crude Substitutes or Placeholders

- Never ship temporary stand-ins, stub dialogs, mismatched system controls, hardcoded fake data, degraded fallback chrome, missing icon states, or half-wired interactions.
- When a native control, icon asset, store capability, or SDK hook is required to replicate Arc faithfully, implement the proper underlying mechanism rather than shipping a placeholder. If a concrete capability gap blocks faithful replication, report the exact blocker and ask the user before scoping anything out.

## 5. User-Facing Microcopy Standard

- Write short, plain, action-oriented copy tailored for normal macOS users, matching Arc's natural consumer tone.
- Never leak internal engineering rules, implementation mechanics (such as process/WebContents/SQLite/TCC/payload/dry-run jargon), or defensive disclaimers into UI text, modals, tooltips, empty states, or toasts.
- Prefer direct verbs and concise sentences over multi-sentence caveats or parenthetical developer explanations.

## 6. Visual Verification of UI, Layout, and Icon Work

- Automated unit tests cannot verify visual quality or Arc fidelity. Never assert layout numbers, spacing constants, colors, or copy strings in unit tests as a substitute for visual checks.
- Verify UI, layout, and icon changes against original Arc reference screenshots via rendered output: inspect headless offscreen 2x Retina PNGs directly with `read_file` when running headless, or perform live app verification.
