---
name: benchmark-research
description: Procedure for analyzing reference browsers (Arc, Yab, Chromium upstream) and turning verified behaviors, UI timings, and architectural trade-offs into RiArc research docs, plans, or RFCs. Activate when studying external browsers, updating `docs/research/`, or deriving roadmap items from reference products.
---

# Benchmarking Reference Browsers

RiArc studies product interactions from Arc and implementation trade-offs from Yab and upstream browsers, translating verified findings into RiArc's unified SDK architecture.

## 1. Evidence-First Analysis

1. Inspect preserved Arc schemas (`StorableSidebar.json`) and measure live window, sidebar, and animation timings directly, recording exact state transitions in `docs/research/arc-analysis.md`.
2. Read actual source code and measured benchmarks from Yab (`docs/research/yab-analysis.md`) instead of relying on marketing summaries. Separate proven wins (such as AppKit sidebar cell reuse and early engine visibility signaling on tab switch) from complexity introduced by Yab's specific CEF helper workarounds.
3. Check Chromium upstream services (`AutocompleteController`, `HistoryTabHelper`, `FaviconService`, `extensions/`, `declarativeNetRequest`) before designing custom client shims.

## 2. Translating Findings to RiArc's SDK Model

Evaluate every benchmarked feature against RiArc's architectural boundaries before adding it to a plan or RFC:

- Express new capabilities through engine-neutral C ABI operations, capability flags (`RI_CAP_*`), and events in `sdk/include/riarc.h` so any engine adapter (Chromium today, or additional engines such as WebKit later) can implement them cleanly.
- Keep `NSWindow`, `ContentStageView`, `SidebarContainerView` presentation and paging, and menu routing in AppKit so large tab trees do not bog down SwiftUI dependency graphs.
- Keep engine-specific headers and types strictly behind `sdk/include/riarc.h`.
- Keep non-browsing subsystems (such as Yab's built-in email client) out of core browser milestones unless explicitly requested.

## 3. Recording Outputs

1. Record dated observations (`YYYY-MM-DD`) and verified source citations in `docs/research/`.
2. Propose milestone updates in `docs/plans/roadmap.md` and ask the user before changing committed priorities.
3. Write a numbered ADR (`docs/decisions/`) for hard-to-reverse choices or an RFC (`docs/rfcs/`) before extending `sdk/include/riarc.h`.
